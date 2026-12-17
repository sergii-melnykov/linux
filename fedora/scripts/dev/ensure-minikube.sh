#!/usr/bin/env bash
# Host-wide shared Minikube (docker driver, Docker as container runtime) + platform layer
# (addons, cert-manager, dev ClusterIssuer, CNPG operators). Local dev only.
#
# There is no image registry: Tilt builds the dev images in the Docker of the node, and the
# pods take them from there. That Docker pulls base images and packages from the lab (zot,
# npm, cargo.lab.local), so the node trusts the lab CA and its network keeps one subnet,
# the one the lab firewall lets through (lab/ansible/roles/host/libvirt/files/allow-forward.sh).
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-minikube}"
# Same network as MINIKUBE_NET in the lab's allow-forward.sh.
MINIKUBE_SUBNET="${MINIKUBE_SUBNET:-192.168.49.0}"
LAB_ROOT_CA="${LAB_ROOT_CA:-${HOME}/.local/share/lab/tls/rootCA.pem}"
# Build cache the Docker of the node may keep; every run prunes what is above it.
NODE_BUILD_CACHE_MAX="${NODE_BUILD_CACHE_MAX:-10GB}"

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/colors.sh
source "${SCRIPT_DIR}/lib/colors.sh"
# shellcheck source=lib/minikube-resources.sh
source "${SCRIPT_DIR}/lib/minikube-resources.sh"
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
  for tool in docker minikube kubectl helm; do
    check_tool "${tool}"
  done
  if ! docker info &>/dev/null; then
    error "Docker daemon is not reachable. Start Docker on the host."
    exit 1
  fi
}

# A cluster of the former setup runs containerd and takes its images from ctlptl-registry.
# minikube does not change the runtime of a cluster that exists.
check_existing_cluster_runtime() {
  local config="${HOME}/.minikube/profiles/${CLUSTER_NAME}/config.json"
  [[ -r "${config}" ]] || return 0
  local runtime
  runtime="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["KubernetesConfig"]["ContainerRuntime"])' "${config}" 2>/dev/null || true)"
  if [[ -n "${runtime}" && "${runtime}" != "docker" ]]; then
    error "Cluster ${CLUSTER_NAME} runs ${runtime}; the dev setup needs the docker runtime."
    info "Create it again (this deletes the dev data of every repo): mise run cluster:nuke && mise run cluster:ensure"
    exit 1
  fi
}

# minikube puts every certificate of ~/.minikube/certs into the trust store of the node
# when it starts. Sets LAB_CA_CHANGED when the node has to start again to get it.
LAB_CA_CHANGED=0
ensure_lab_ca_for_node() {
  local dest="${HOME}/.minikube/certs/lab-rootCA.pem"
  if [[ ! -r "${LAB_ROOT_CA}" ]]; then
    warn "No lab CA at ${LAB_ROOT_CA}: the node will not trust zot.lab.local."
    return 0
  fi
  if cmp -s "${LAB_ROOT_CA}" "${dest}" 2>/dev/null; then
    return 0
  fi
  mkdir -p "$(dirname "${dest}")"
  cp "${LAB_ROOT_CA}" "${dest}"
  LAB_CA_CHANGED=1
  info "Lab CA copied for the Minikube node."
}

cluster_running() {
  [[ "$(minikube status -p "${CLUSTER_NAME}" --format '{{.Host}}{{.Kubelet}}{{.APIServer}}' 2>/dev/null)" == "RunningRunningRunning" ]]
}

start_cluster() {
  compute_minikube_resources

  local -a flags=(
    --profile "${CLUSTER_NAME}"
    --driver=docker
    --container-runtime=docker
    "--subnet=${MINIKUBE_SUBNET}"
    "--cpus=${MINIKUBE_CPUS}"
    "--memory=${MINIKUBE_MEM}"
  )
  if [[ -n "${MINIKUBE_KUBERNETES_VERSION:-}" ]]; then
    info "Using Kubernetes version: ${MINIKUBE_KUBERNETES_VERSION}"
    flags+=("--kubernetes-version=${MINIKUBE_KUBERNETES_VERSION}")
  fi

  info "Starting shared Minikube (Docker runtime, no registry)..."
  minikube start "${flags[@]}"
  success "Cluster is ready."
}

# Not fatal: the cluster works, only image builds that need the lab fail.
check_node_reaches_lab() {
  [[ -r "${LAB_ROOT_CA}" ]] || return 0
  local subnet
  subnet="$(docker network inspect "${CLUSTER_NAME}" -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>/dev/null || true)"
  if [[ "${subnet}" != "${MINIKUBE_SUBNET}/24" ]]; then
    warn "Minikube network is ${subnet:-unknown}, the lab firewall expects ${MINIKUBE_SUBNET}/24."
  fi
  # Any HTTP answer will do (zot answers 401 without a login); no connection or an
  # untrusted certificate will not.
  if ! minikube ssh -p "${CLUSTER_NAME}" -- "curl -sS -o /dev/null --max-time 5 https://zot.lab.local/v2/" &>/dev/null; then
    warn "The node does not reach https://zot.lab.local: dev image builds will fail."
    info "Check the lab firewall rule (sudo /usr/local/sbin/lab-allow-forward.sh) and that the lab VMs run."
  fi
}

# The Docker of the node holds everything Tilt built. Tilt removes old image tags itself
# (docker_prune_settings in each Tiltfile); this removes the layers no tag names any more
# and the build cache above the limit.
prune_node_docker() {
  minikube ssh -p "${CLUSTER_NAME}" -- \
    "docker image prune -f >/dev/null && docker builder prune -a -f --max-used-space ${NODE_BUILD_CACHE_MAX} >/dev/null" \
    || warn "Could not prune the Docker of the node."
}

ensure_kubeconfig_permissions() {
  local kubeconfig_path="${KUBECONFIG:-${HOME}/.kube/config}"
  if [[ -f "${kubeconfig_path}" ]]; then
    chmod 600 "${kubeconfig_path}" 2>/dev/null || warn "Could not chmod 600 ${kubeconfig_path}"
  fi
}

main() {
  check_cluster_tools
  check_existing_cluster_runtime
  ensure_lab_ca_for_node
  if [[ "${LAB_CA_CHANGED}" == "1" ]] || ! cluster_running; then
    start_cluster
  fi
  check_node_reaches_lab
  prune_node_docker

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

  success "Shared cluster ${CLUSTER_NAME} ready (DEV_TLS_MODE=${DEV_TLS_MODE}, issuer ${DEV_CLUSTER_ISSUER})."
}

main "$@"