#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/colors.sh
source "${SCRIPT_DIR}/lib/colors.sh"
# shellcheck source=platform-versions.env
source "${SCRIPT_DIR}/platform-versions.env"
# shellcheck source=lib/platform-mkcert-issuer.sh
source "${SCRIPT_DIR}/lib/platform-mkcert-issuer.sh"

DEV_REGISTRY_PORT="${DEV_REGISTRY_PORT:-5050}"

if command -v minikube &>/dev/null; then
  info "minikube status:"
  minikube status 2>&1 || true
else
  warn "minikube not in PATH"
fi

echo
if command -v ctlptl &>/dev/null; then
  info "ctlptl cluster:"
  ctlptl get cluster 2>&1 || true
  echo
  info "ctlptl registry:"
  ctlptl get registry 2>&1 || true
fi

echo
if docker container inspect ctlptl-registry &>/dev/null; then
  docker port ctlptl-registry 5000/tcp 2>/dev/null || true
else
  warn "ctlptl-registry not found — run cluster:ensure"
fi

if docker network inspect minikube &>/dev/null; then
  echo
  docker network inspect minikube -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{"\n"}}{{end}}' 2>/dev/null || true
fi

if command -v kubectl &>/dev/null && kubectl cluster-info &>/dev/null; then
  echo
  info "Platform layer:"
  minikube addons list 2>/dev/null | grep -E "^\| (ingress|metrics-server|storage-provisioner|default-storageclass) " || true
  helm list -A --filter '^(cert-manager|trust-manager|cloudnative-pg|plugin-barman-cloud)$' 2>&1 || true
  resolve_dev_tls_mode || true
  info "DEV_TLS_MODE=${DEV_TLS_MODE:-unknown}, DEV_CLUSTER_ISSUER=${DEV_CLUSTER_ISSUER}"
  kubectl get clusterissuer "${DEV_CLUSTER_ISSUER_SELFSIGNED:-dev-selfsigned}" 2>&1 || warn "ClusterIssuer dev-selfsigned missing"
  if [[ "${DEV_TLS_MODE:-}" == "mkcert" ]]; then
    kubectl get clusterissuer "${DEV_CLUSTER_ISSUER_MKCERT:-dev-mkcert}" 2>&1 || warn "ClusterIssuer dev-mkcert missing — run cluster:ensure"
    kubectl get bundle "${DEV_TRUST_BUNDLE_NAME:-dev-mkcert-trust}" 2>&1 || warn "trust Bundle missing"
  fi
fi

info "Local dev registry: localhost:${DEV_REGISTRY_PORT} (ctlptl-registry)"
info "Home k3s on this host may still use :5000 (docker-registry) — separate from minikube dev"