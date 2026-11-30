#!/bin/bash
# Shared sslip.io helpers for the host Minikube: ingress IP + prefixed hostnames.
# Source from any dev repo (see parsing-platform bootstrap-scripts/lib/ensure-shared-cluster.sh).
#
#   dev_ingress_ip                   -> 192.168.49.2
#   dev_sslip_base [ip]              -> 192.168.49.2.sslip.io
#   dev_sslip_prefix <repo>          -> parsing   (from dev-domains.conf)
#   dev_sslip_fqdn <repo> <role> [base]  -> parsing-app.192.168.49.2.sslip.io

_DEV_SSLIP_LIB_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEV_DOMAINS_CONF="${DEV_DOMAINS_CONF:-${_DEV_SSLIP_LIB_DIR}/../dev-domains.conf}"

_dev_sslip_err() {
  if declare -F error >/dev/null; then error "$*"; else echo "ERROR: $*" >&2; fi
}

dev_ingress_ip() {
  local ip=""

  if [[ -n "${INGRESS_IP:-}" ]]; then
    printf '%s\n' "${INGRESS_IP}"
    return 0
  fi

  if command -v minikube &>/dev/null && minikube status -p minikube &>/dev/null 2>&1; then
    ip="$(minikube ip -p minikube 2>/dev/null || true)"
  fi
  if [[ -z "${ip}" ]]; then
    ip="$(kubectl get svc -n ingress-nginx ingress-nginx-controller \
      -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
  fi
  if [[ -z "${ip}" ]]; then
    ip="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null || true)"
  fi

  if [[ -z "${ip}" ]]; then
    _dev_sslip_err "Could not detect ingress IP for sslip.io hostnames (set INGRESS_IP, e.g. 192.168.49.2)."
    return 1
  fi
  printf '%s\n' "${ip}"
}

dev_sslip_base() {
  local ip="${1:-}"
  [[ -n "${ip}" ]] || ip="$(dev_ingress_ip)" || return 1
  printf '%s.sslip.io\n' "${ip}"
}

# Prints "<repo> <prefix>" lines; fails on malformed or duplicate prefixes.
_dev_sslip_entries() {
  if [[ ! -f "${DEV_DOMAINS_CONF}" ]]; then
    _dev_sslip_err "Domain registry not found: ${DEV_DOMAINS_CONF} (re-run linux/fedora scripts/setup/10_mise.sh)."
    return 1
  fi
  awk -F= '
    /^[[:space:]]*(#|$)/ { next }
    NF != 2 || $1 !~ /^[a-z0-9-]+$/ || $2 !~ /^[a-z0-9-]+$/ {
      printf "bad line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1; next
    }
    seen[$2]++ { printf "duplicate prefix %s (repo %s)\n", $2, $1 > "/dev/stderr"; bad = 1; next }
    { print $1, $2 }
    END { exit bad }
  ' "${DEV_DOMAINS_CONF}"
}

dev_sslip_prefix() {
  local repo="${1:?repo required}" entries r p
  entries="$(_dev_sslip_entries)" || { _dev_sslip_err "Invalid ${DEV_DOMAINS_CONF}"; return 1; }
  while read -r r p; do
    if [[ "${r}" == "${repo}" ]]; then
      printf '%s\n' "${p}"
      return 0
    fi
  done <<<"${entries}"
  _dev_sslip_err "Repo '${repo}' is not registered in ${DEV_DOMAINS_CONF}."
  return 1
}

dev_sslip_fqdn() {
  local repo="${1:?repo required}" role="${2:?role required}" base="${3:-}" prefix
  prefix="$(dev_sslip_prefix "${repo}")" || return 1
  [[ -n "${base}" ]] || base="$(dev_sslip_base)" || return 1
  printf '%s-%s.%s\n' "${prefix}" "${role}" "${base}"
}
