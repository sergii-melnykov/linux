#!/bin/bash
# trust-manager + Bundle for mkcert CA distribution. Source after colors.sh and platform-versions.env.

_DEV_TRUST_BUNDLE_NAME="${DEV_TRUST_BUNDLE_NAME:-dev-mkcert-trust}"
_DEV_MKCERT_CA_SECRET="${DEV_MKCERT_CA_SECRET:-dev-mkcert-ca}"

ensure_trust_manager() {
  info "Ensuring trust-manager ${TRUST_MANAGER_VERSION}..."
  helm repo add jetstack https://charts.jetstack.io --force-update >/dev/null
  helm upgrade --install trust-manager jetstack/trust-manager \
    --namespace cert-manager \
    --version "${TRUST_MANAGER_VERSION}" \
    --set secretTargets.enabled=true \
    --set "secretTargets.authorizedSecrets[0]=${_DEV_MKCERT_CA_SECRET}" \
    --wait --timeout "${HELM_PLATFORM_TIMEOUT}"
  kubectl -n cert-manager rollout status deployment/trust-manager --timeout=300s
  success "trust-manager ready."
}

ensure_dev_mkcert_trust_bundle() {
  info "Ensuring Bundle ${_DEV_TRUST_BUNDLE_NAME}..."
  kubectl apply -f - <<EOF
apiVersion: trust.cert-manager.io/v1alpha1
kind: Bundle
metadata:
  name: ${_DEV_TRUST_BUNDLE_NAME}
  labels:
    app.kubernetes.io/managed-by: fedora-dev-cluster-ensure
spec:
  sources:
  - useDefaultCAs: true
  - secret:
      name: ${_DEV_MKCERT_CA_SECRET}
      key: tls.crt
  target:
    configMap:
      key: root-certs.pem
    namespaceSelector:
      matchExpressions:
      - key: kubernetes.io/metadata.name
        operator: Exists
EOF
  success "Bundle ${_DEV_TRUST_BUNDLE_NAME} applied."
}