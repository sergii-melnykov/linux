#!/usr/bin/env bash
# Re-sync mkcert root into the cluster after local CA rotation (no full cluster:ensure).
set -euo pipefail

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/colors.sh
source "${SCRIPT_DIR}/lib/colors.sh"
# shellcheck source=platform-versions.env
source "${SCRIPT_DIR}/platform-versions.env"
# shellcheck source=lib/platform-mkcert-issuer.sh
source "${SCRIPT_DIR}/lib/platform-mkcert-issuer.sh"
# shellcheck source=lib/platform-trust-manager.sh
source "${SCRIPT_DIR}/lib/platform-trust-manager.sh"

if ! command -v kubectl &>/dev/null; then
  error "kubectl not in PATH."
  exit 1
fi

resolve_dev_tls_mode || {
  error "DEV_TLS_MODE is selfsigned; mkcert sync not applicable."
  exit 1
}

ensure_dev_mkcert_ca_secret
ensure_dev_mkcert_cluster_issuer
if command -v helm &>/dev/null && kubectl get deployment -n cert-manager trust-manager &>/dev/null 2>&1; then
  ensure_dev_mkcert_trust_bundle
fi

success "mkcert CA synced; issuer ${DEV_CLUSTER_ISSUER}. Re-run Tilt (mise run up) to refresh ingress certificates if needed."