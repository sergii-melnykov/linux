#!/usr/bin/env bash
# Delete the shared Minikube cluster: the dev data and the built dev images of every repo on
# this host go with it.
set -euo pipefail

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/colors.sh
source "${SCRIPT_DIR}/lib/colors.sh"

confirm() {
  if [[ "${NUKE_SKIP_CONFIRM:-}" == "1" || "${NUKE_SKIP_CONFIRM:-}" == "true" ]]; then
    return 0
  fi
  if [[ ! -t 0 ]]; then
    error "Refusing to nuke without a TTY. Set NUKE_SKIP_CONFIRM=1 to override."
    exit 1
  fi
  echo ""
  warn "Deletes shared Minikube for ALL repos: dev databases and built dev images."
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

  success "Done. Run: mise run cluster:ensure"
}

main "$@"
