#!/usr/bin/env bash
# Host-wide shared Minikube + ctlptl-registry (:5050) + platform layer (addons, cert-manager,
# dev ClusterIssuer, CNPG operators). Local dev only (unrelated to k3s :5000 or remote prod registry).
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