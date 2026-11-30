#!/bin/bash
# Shared cluster-scoped operators (CloudNativePG + barman-cloud plugin).
# Source after colors.sh and platform-versions.env. Requires cert-manager (barman plugin uses Certificates).

ensure_cnpg_operator() {
  info "Ensuring cloudnative-pg ${CNPG_VERSION}..."
  helm repo add cnpg https://cloudnative-pg.github.io/charts --force-update >/dev/null
  helm upgrade --install cloudnative-pg cnpg/cloudnative-pg \
    --namespace cnpg-system --create-namespace \
    --version "${CNPG_VERSION}" \
    --wait --timeout "${HELM_PLATFORM_TIMEOUT}"
  success "cloudnative-pg ready."
}

ensure_barman_cloud_plugin() {
  info "Ensuring plugin-barman-cloud ${BARMAN_PLUGIN_VERSION}..."
  helm upgrade --install plugin-barman-cloud cnpg/plugin-barman-cloud \
    --namespace cnpg-system \
    --version "${BARMAN_PLUGIN_VERSION}" \
    --disable-openapi-validation \
    --wait --timeout "${HELM_PLATFORM_TIMEOUT}"
  success "plugin-barman-cloud ready."
}

ensure_platform_operators() {
  ensure_cnpg_operator
  ensure_barman_cloud_plugin
}
