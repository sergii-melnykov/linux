#!/bin/bash
# mkcert root → cert-manager Secret + ClusterIssuer dev-mkcert. Source after colors.sh.

_DEV_MKCERT_CA_SECRET="${DEV_MKCERT_CA_SECRET:-dev-mkcert-ca}"
_DEV_MKCERT_ISSUER="${DEV_MKCERT_ISSUER:-dev-mkcert}"

_mkcert_root_paths() {
  local caroot crt key
  if ! command -v mkcert &>/dev/null; then
    return 1
  fi
  caroot="$(mkcert -CAROOT 2>/dev/null)" || return 1
  crt="${caroot}/rootCA.pem"
  key="${caroot}/rootCA-key.pem"
  if [[ ! -f "${crt}" || ! -f "${key}" ]]; then
    return 1
  fi
  printf '%s\n%s\n' "${crt}" "${key}"
}

# Sets DEV_TLS_MODE and DEV_CLUSTER_ISSUER. Returns 0 if mkcert mode, 1 if selfsigned.
resolve_dev_tls_mode() {
  if [[ "${DEV_TLS_MODE:-}" == "selfsigned" ]]; then
    export DEV_TLS_MODE=selfsigned
    export DEV_CLUSTER_ISSUER="${DEV_CLUSTER_ISSUER_SELFSIGNED:-dev-selfsigned}"
    return 1
  fi
  if [[ "${DEV_TLS_MODE:-}" == "mkcert" ]]; then
    if _mkcert_root_paths >/dev/null; then
      export DEV_TLS_MODE=mkcert
      export DEV_CLUSTER_ISSUER="${DEV_CLUSTER_ISSUER_MKCERT:-dev-mkcert}"
      return 0
    fi
    warn "DEV_TLS_MODE=mkcert but mkcert root not found — falling back to selfsigned."
    export DEV_TLS_MODE=selfsigned
    export DEV_CLUSTER_ISSUER="${DEV_CLUSTER_ISSUER_SELFSIGNED:-dev-selfsigned}"
    return 1
  fi
  # auto
  if _mkcert_root_paths >/dev/null; then
    export DEV_TLS_MODE=mkcert
    export DEV_CLUSTER_ISSUER="${DEV_CLUSTER_ISSUER_MKCERT:-dev-mkcert}"
    return 0
  fi
  warn "mkcert not found (install: sudo bash linux/fedora/scripts/setup/26_mkcert.sh). Using selfsigned issuer."
  export DEV_TLS_MODE=selfsigned
  export DEV_CLUSTER_ISSUER="${DEV_CLUSTER_ISSUER_SELFSIGNED:-dev-selfsigned}"
  return 1
}

ensure_dev_mkcert_ca_secret() {
  local crt key
  mapfile -t _paths < <(_mkcert_root_paths) || {
    error "mkcert root CA missing."
    return 1
  }
  crt="${_paths[0]}"
  key="${_paths[1]}"

  info "Syncing mkcert root into Secret ${_DEV_MKCERT_CA_SECRET} (namespace cert-manager)..."
  kubectl create namespace cert-manager --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl create secret tls "${_DEV_MKCERT_CA_SECRET}" \
    --cert="${crt}" \
    --key="${key}" \
    -n cert-manager \
    --dry-run=client -o yaml | kubectl apply -f -
}

ensure_dev_mkcert_cluster_issuer() {
  local attempt
  info "Ensuring ClusterIssuer ${_DEV_MKCERT_ISSUER} (CA)..."
  for attempt in $(seq 1 30); do
    if kubectl apply -f - >/dev/null 2>&1 <<EOF
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: ${_DEV_MKCERT_ISSUER}
  labels:
    app.kubernetes.io/managed-by: fedora-dev-cluster-ensure
spec:
  ca:
    secretName: ${_DEV_MKCERT_CA_SECRET}
EOF
    then
      success "ClusterIssuer ${_DEV_MKCERT_ISSUER} ready."
      return 0
    fi
    sleep 2
  done
  error "Could not apply ClusterIssuer ${_DEV_MKCERT_ISSUER}."
  return 1
}

ensure_dev_mkcert_issuer() {
  ensure_dev_mkcert_ca_secret || return 1
  ensure_dev_mkcert_cluster_issuer || return 1
}