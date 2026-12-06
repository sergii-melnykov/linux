#!/usr/bin/env bash
# Acceptance check from the Fedora host. External behavior only.
# Kellnr 7.5 GET /api/v1/health stays unauthenticated (upstream helm probes).
set -euo pipefail

if [[ "${EUID}" -eq 0 ]]; then
  echo "Run as the login user, not root." >&2
  exit 1
fi

INFRA_IP=192.168.130.10
APPS_IP=192.168.130.20
CA="${HOME}/.local/share/lab/tls/rootCA.pem"
SSH_KEY="${HOME}/.ssh/id_ed25519"
SSH_USER="$(id -un)"
errors=()
kube_tmp=""

drop_kube() {
  [[ -z "${kube_tmp}" ]] || rm -f "${kube_tmp}"
  kube_tmp=""
}
trap drop_kube EXIT

note() {
  errors+=("$1")
}

ssh_guest() {
  local host="$1"
  shift
  ssh \
    -i "${SSH_KEY}" \
    -o IdentitiesOnly=yes \
    -o BatchMode=yes \
    -o ConnectTimeout=10 \
    -o StrictHostKeyChecking=accept-new \
    "${SSH_USER}@${host}" \
    "$@"
}

want_host() {
  local name="$1"
  local ip="$2"
  local got
  got="$(getent hosts "${name}" | awk 'NR==1 { print $1 }' || true)"
  if [[ "${got}" != "${ip}" ]]; then
    note "${name} resolves to ${got:-nothing}, want ${ip}"
  fi
}

https_code() {
  local url="$1"
  local err code
  err="$(mktemp)"
  code="$(
    curl \
      --silent \
      --show-error \
      --cacert "${CA}" \
      --max-time 15 \
      --output /dev/null \
      --write-out '%{http_code}' \
      "${url}" 2>"${err}" || true
  )"
  if [[ ! "${code}" =~ ^[23][0-9][0-9]$ ]]; then
    note "HTTPS ${url} returned ${code:-none}: $(head -n 1 "${err}")"
  fi
  rm -f "${err}"
}

check_dns() {
  want_host git.lab.local "${INFRA_IP}"
  want_host npm.lab.local "${INFRA_IP}"
  want_host cargo.lab.local "${INFRA_IP}"
  want_host zot.lab.local "${INFRA_IP}"
  want_host nadom.lab.local "${APPS_IP}"
  want_host notebook.lab.local "${APPS_IP}"
}

check_https() {
  local url
  if [[ ! -f "${CA}" ]]; then
    note "missing ${CA}"
    return 0
  fi
  for url in \
    "https://git.lab.local/" \
    "https://npm.lab.local/" \
    "https://cargo.lab.local/api/v1/health" \
    "https://zot.lab.local/v2/"
  do
    https_code "${url}"
  done
}

check_node() {
  local statuses ready bad line
  if ! command -v kubectl >/dev/null 2>&1; then
    note "kubectl is not on PATH"
    return 0
  fi
  kube_tmp="$(mktemp)"
  chmod 600 "${kube_tmp}"
  if ! ssh_guest "${APPS_IP}" sudo cat /etc/rancher/k3s/k3s.yaml >"${kube_tmp}"; then
    note "could not read apps-vm kubeconfig"
    drop_kube
    return 0
  fi
  sed -i \
    -e "s#https://127.0.0.1:6443#https://${APPS_IP}:6443#" \
    -e "s#https://localhost:6443#https://${APPS_IP}:6443#" \
    "${kube_tmp}"
  if ! statuses="$(kubectl --kubeconfig "${kube_tmp}" get nodes -o jsonpath='{range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' 2>&1)"; then
    note "kubectl get nodes failed: $(printf '%s\n' "${statuses}" | head -n 1)"
    drop_kube
    return 0
  fi
  drop_kube
  ready=0
  bad=0
  while IFS= read -r line; do
    [[ -n "${line}" ]] || continue
    if [[ "${line}" == "True" ]]; then
      ready=$((ready + 1))
    else
      bad=$((bad + 1))
    fi
  done <<<"${statuses}"
  if ((ready < 1 || bad > 0)); then
    note "apps-vm node is not Ready"
  fi
}

check_compose() {
  local file="$1"
  local envfile="$2"
  local out rc
  set +e
  out="$(
    ssh_guest "${APPS_IP}" sudo bash -s -- "${file}" "${envfile}" 2>&1 <<'EOS'
set -euo pipefail
file=$1
envfile=$2
if [[ ! -f "$file" ]]; then
  echo "missing $file"
  exit 1
fi
if [[ ! -f "$envfile" ]]; then
  echo "missing $envfile"
  exit 1
fi
services_text="$(docker-compose --env-file "$envfile" --file "$file" config --services)"
ids_text="$(docker-compose --env-file "$envfile" --file "$file" ps -q)"
declare -A running=()
while IFS= read -r id; do
  [[ -n "$id" ]] || continue
  line="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}} {{.State.Status}}' "$id")"
  svc="${line%% *}"
  status="${line##* }"
  if [[ "$status" == running && -n "$svc" ]]; then
    running["$svc"]=1
  fi
done <<<"$ids_text"
if [[ -z "${services_text//[[:space:]]/}" ]]; then
  echo "no services in $file"
  exit 1
fi
missing=""
while IFS= read -r svc; do
  [[ -n "$svc" ]] || continue
  if [[ -z "${running[$svc]:-}" ]]; then
    missing="${missing} ${svc}"
  fi
done <<<"$services_text"
if [[ -n "$missing" ]]; then
  echo "not running:${missing}"
  exit 1
fi
echo "running"
EOS
  )"
  rc=$?
  set -e
  if ((rc != 0)); then
    note "${file}: $(printf '%s\n' "${out}" | head -n 1)"
  fi
}

check_backup() {
  local role="$1"
  local out rc
  set +e
  out="$(
    ssh_guest "${INFRA_IP}" \
      sudo rclone lsf \
      --config /etc/lab/backup/rclone.conf \
      --files-only \
      -R \
      "r2:lab-backup/lab/${role}" 2>&1
  )"
  rc=$?
  set -e
  if ((rc != 0)); then
    note "rclone lsf lab/${role} failed: $(printf '%s\n' "${out}" | head -n 1)"
    return 0
  fi
  if [[ -z "${out//[[:space:]]/}" ]]; then
    note "no backup object under lab/${role}"
  fi
}

check_dns
check_https
check_node
check_compose /etc/lab/nadom/compose.yml /etc/lab/nadom.env
check_compose /etc/lab/notebook/compose.yml /etc/lab/notebook.env
check_backup infra
check_backup apps

if ((${#errors[@]} > 0)); then
  printf '%s\n' "${errors[@]}" >&2
  exit 1
fi
echo "lab verify ok"
