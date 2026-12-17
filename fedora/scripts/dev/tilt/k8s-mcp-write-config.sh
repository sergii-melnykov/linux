#!/usr/bin/env bash
# Write kubernetes-mcp-server config (host only; invoked from Tiltfile local_resource).
set -euo pipefail

CONF_DIR="${1:?}"
BIND="${2:?}"
PORT="${3:?}"

mkdir -p "${CONF_DIR}"
chmod 700 "${CONF_DIR}"
umask 077
kubectl config view --minify --flatten --context=minikube >"${CONF_DIR}/kubeconfig"
cat >"${CONF_DIR}/config.toml" <<EOF
port = "${PORT}"
bind_address = "${BIND}"
kubeconfig = "${CONF_DIR}/kubeconfig"
read_only = true

[[denied_resources]]
group = ""
version = "v1"
kind = "Secret"
EOF