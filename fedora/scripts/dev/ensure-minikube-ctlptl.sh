#!/usr/bin/env bash
# Host-wide shared Minikube + ctlptl-registry (:5050) + platform layer (addons, cert-manager,
# dev ClusterIssuer, CNPG operators). Local dev only (unrelated to the remote prod registry).
set -euo pipefail

DEV_REGISTRY_PORT="${DEV_REGISTRY_PORT:-5050}"
REGISTRY_NAME="${REGISTRY_NAME:-ctlptl-registry}"
CLUSTER_NAME="${CLUSTER_NAME:-minikube}"

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/colors.sh
source "${SCRIPT_DIR}/lib/colors.sh"
# shellcheck source=lib/minikube-resources.sh
source "${SCRIPT_DIR}/lib/minikube-resources.sh"
# shellcheck source=lib/minikube-docker-preflight.sh
source "${SCRIPT_DIR}/lib/minikube-docker-preflight.sh"
# shellcheck source=lib/minikube-registry-connect.sh
source "${SCRIPT_DIR}/lib/minikube-registry-connect.sh"
# shellcheck source=platform-versions.env
source "${SCRIPT_DIR}/platform-versions.env"
# shellcheck source=lib/minikube-addons.sh
source "${SCRIPT_DIR}/lib/minikube-addons.sh"
# shellcheck source=lib/platform-cert-manager.sh
source "${SCRIPT_DIR}/lib/platform-cert-manager.sh"
# shellcheck source=lib/platform-mkcert-issuer.sh
source "${SCRIPT_DIR}/lib/platform-mkcert-issuer.sh"
# shellcheck source=lib/platform-trust-manager.sh
source "${SCRIPT_DIR}/lib/platform-trust-manager.sh"
# shellcheck source=lib/platform-operators.sh
source "${SCRIPT_DIR}/lib/platform-operators.sh"

check_tool() {
  if ! command -v "$1" &>/dev/null; then
    error "$1 is not installed. Run: mise install"
    exit 1
  fi
}

check_cluster_tools() {
  local tool
  for tool in docker minikube kubectl ctlptl helm; do
    check_tool "${tool}"
  done
  if ! docker info &>/dev/null; then
    error "Docker daemon is not reachable. Start Docker on the host."
    exit 1
  fi
}

ensure_docker_insecure_registry() {
  local port="$1"
  if docker info 2>/dev/null | grep -qF "localhost:${port}"; then
    return 0
  fi
  if docker info 2>/dev/null | grep -qF "127.0.0.1:${port}"; then
    return 0
  fi
  error "Docker must allow push to ctlptl-registry (plain HTTP on :${port})."
  info "One-time fix (merges /etc/docker/daemon.json, then restarts Docker):"
  cat <<EOF
  sudo python3 - <<'PY'
import json, pathlib
p = pathlib.Path("/etc/docker/daemon.json")
data = json.loads(p.read_text()) if p.exists() and p.read_text().strip() else {}
regs = set(data.get("insecure-registries", []))
regs.update(["localhost:${port}", "127.0.0.1:${port}"])
data["insecure-registries"] = sorted(regs)
p.write_text(json.dumps(data, indent=2) + "\\n")
PY
  sudo systemctl restart docker
EOF
  exit 1
}

# BuildKit's default GC drops cache mounts (cargo registry, cargo target, yarn cache) that no
# build used for 48 hours, so dev images rebuild from nothing after a weekend. The custom
# policy keeps them for 30 days. Not fatal: builds work without it, only slower after a pause.
ensure_docker_build_cache_gc() {
  local daemon_json="/etc/docker/daemon.json"
  if [[ -r "${daemon_json}" ]] && python3 - "${daemon_json}" <<'PY' 2>/dev/null; then
import json, sys
data = json.load(open(sys.argv[1]))
sys.exit(0 if data.get("builder", {}).get("gc", {}).get("policy") else 1)
PY
    return 0
  fi
  warn "Docker build cache GC uses the defaults: cache mounts unused for 48h are deleted."
  info "One-time fix (merges ${daemon_json}, then restarts Docker; running containers stop):"
  cat <<'EOF'
  sudo python3 - <<'PY'
import json, pathlib, shutil
p = pathlib.Path("/etc/docker/daemon.json")
data = json.loads(p.read_text()) if p.exists() and p.read_text().strip() else {}
root = pathlib.Path("/var/lib/docker")
disk_gb = shutil.disk_usage(root if root.exists() else "/").total // 10**9
# Rules 2-4 repeat Docker's defaults (10% / 80% / 20% of the disk); rule 1 is the change.
limits = {
    "reservedSpace": "%dGB" % (disk_gb // 10),
    "maxUsedSpace": "%dGB" % (disk_gb * 8 // 10),
    "minFreeSpace": "%dGB" % (disk_gb * 2 // 10),
}
data.setdefault("builder", {})["gc"] = {
    "enabled": True,
    "policy": [
        {
            "filter": ["type=source.local,type=exec.cachemount,type=source.git.checkout"],
            "keepDuration": "720h",
            "reservedSpace": "80GB",
        },
        dict(limits, keepDuration="1440h"),
        dict(limits),
        dict(limits, all=True),
    ],
}
p.write_text(json.dumps(data, indent=2) + "\n")
PY
  sudo systemctl restart docker
  docker buildx inspect | grep -A4 'GC Policy rule#0'   # expect Keep Duration: 720h0m0s
EOF
}

apply_ctlptl_cluster() {
  compute_minikube_resources

  local k8s_version_line=""
  if [[ -n "${MINIKUBE_KUBERNETES_VERSION:-}" ]]; then
    info "Using Kubernetes version: ${MINIKUBE_KUBERNETES_VERSION}"
    k8s_version_line="kubernetesVersion: ${MINIKUBE_KUBERNETES_VERSION}"
  fi

  local ctlptl_config
  ctlptl_config="$(mktemp)"

  cat > "${ctlptl_config}" <<EOF
apiVersion: ctlptl.dev/v1alpha1
kind: Registry
name: ${REGISTRY_NAME}
port: ${DEV_REGISTRY_PORT}
---
apiVersion: ctlptl.dev/v1alpha1
kind: Cluster
name: ${CLUSTER_NAME}
product: minikube
registry: ${REGISTRY_NAME}
${k8s_version_line}
minikube:
  startFlags:
    - "--driver=docker"
    - "--cpus=${MINIKUBE_CPUS}"
    - "--memory=${MINIKUBE_MEM}"
EOF

  info "Ensuring shared Minikube and ${REGISTRY_NAME} on localhost:${DEV_REGISTRY_PORT}..."
  minikube_docker_network_preflight || exit 1
  ctlptl apply -f "${ctlptl_config}"
  rm -f "${ctlptl_config}"
  ensure_registry_on_minikube_network || exit 1
  success "Cluster and registry are ready."
}

ensure_kubeconfig_permissions() {
  local kubeconfig_path="${KUBECONFIG:-${HOME}/.kube/config}"
  if [[ -f "${kubeconfig_path}" ]]; then
    chmod 600 "${kubeconfig_path}" 2>/dev/null || warn "Could not chmod 600 ${kubeconfig_path}"
  fi
}

main() {
  check_cluster_tools
  ensure_docker_insecure_registry "${DEV_REGISTRY_PORT}"
  ensure_docker_build_cache_gc
  apply_ctlptl_cluster

  info "Switching context to ${CLUSTER_NAME}"
  kubectl config use-context "${CLUSTER_NAME}"
  ensure_kubeconfig_permissions

  ensure_minikube_platform_addons "${SCRIPT_DIR}/manifests"
  ensure_cert_manager
  ensure_dev_cluster_issuer

  if resolve_dev_tls_mode; then
    ensure_dev_mkcert_issuer
    ensure_trust_manager
    ensure_dev_mkcert_trust_bundle
  fi

  ensure_platform_operators

  success "Shared cluster ${CLUSTER_NAME} ready (${REGISTRY_NAME} on localhost:${DEV_REGISTRY_PORT}, DEV_TLS_MODE=${DEV_TLS_MODE}, issuer ${DEV_CLUSTER_ISSUER})."
}

main "$@"