#!/usr/bin/env bash
# Delete the shared Minikube cluster and ctlptl-registry (:5050). Affects every repo on this host.
# Does not touch host :5000 docker-registry (home k3s) or any remote prod registry.
set -euo pipefail

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/colors.sh
source "${SCRIPT_DIR}/lib/colors.sh"

REGISTRY_NAME="${REGISTRY_NAME:-ctlptl-registry}"

confirm() {
  if [[ "${NUKE_SKIP_CONFIRM:-}" == "1" || "${NUKE_SKIP_CONFIRM:-}" == "true" ]]; then
    return 0
  fi
  if [[ ! -t 0 ]]; then
    error "Refusing to nuke without a TTY. Set NUKE_SKIP_CONFIRM=1 to override."
    exit 1
  fi
  echo ""
  warn "Deletes shared Minikube and ${REGISTRY_NAME} (:5050) for ALL repos. Legacy :5000 docker-registry is not touched."
  read -r -p "Type 'nuke' to continue: " answer
  if [[ "${answer}" != "nuke" ]]; then
    info "Aborted."
    exit 1
  fi
}

main() {
  confirm

  if command -v minikube &>/dev/null; then
    info "Deleting Minikube profile minikube..."
    minikube delete -p minikube 2>/dev/null || minikube delete 2>/dev/null || true
  fi

  if command -v ctlptl &>/dev/null && ctlptl get registry "${REGISTRY_NAME}" &>/dev/null; then
    info "Deleting registry ${REGISTRY_NAME}..."
    ctlptl delete registry "${REGISTRY_NAME}" || true
  elif docker container inspect "${REGISTRY_NAME}" &>/dev/null; then
    docker rm -f "${REGISTRY_NAME}" || true
  fi

  success "Done. Run: mise run cluster:ensure"
}

main "$@"
