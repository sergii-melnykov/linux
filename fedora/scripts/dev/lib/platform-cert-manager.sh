#!/bin/bash
# Shared cert-manager + dev ClusterIssuer. Source after colors.sh and platform-versions.env.

ensure_cert_manager() {
  info "Ensuring cert-manager ${CERT_MANAGER_VERSION}..."
  helm repo add jetstack https://charts.jetstack.io --force-update >/dev/null
  helm upgrade --install cert-manager jetstack/cert-manager \
    --namespace cert-manager --create-namespace \
    --version "${CERT_MANAGER_VERSION}" \
    --set crds.enabled=true \
    --wait --timeout "${HELM_PLATFORM_TIMEOUT}"
  kubectl -n cert-manager rollout status deployment/cert-manager-webhook --timeout=300s
  success "cert-manager ready."
}

ensure_dev_cluster_issuer() {
  local issuer="${DEV_CLUSTER_ISSUER_SELFSIGNED:-dev-selfsigned}"
  local attempt
  info "Ensuring ClusterIssuer ${issuer}..."
  # Webhook may need a few seconds before it accepts ClusterIssuer objects.
  for attempt in $(seq 1 30); do
    if kubectl apply -f - >/dev/null 2>&1 <<EOF
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: ${issuer}
  labels:
    app.kubernetes.io/managed-by: fedora-dev-cluster-ensure
spec:
  selfSigned: {}
EOF
    then
      success "ClusterIssuer ${issuer} ready."
      return 0
    fi
    sleep 2
  done
  error "Could not apply ClusterIssuer ${issuer} (cert-manager webhook not ready)."
  return 1
}
