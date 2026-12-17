#!/bin/bash
# Shared Minikube addon helpers. Source after colors.sh.

ensure_minikube_addon() {
  local addon="$1"

  if ! command -v minikube &>/dev/null; then
    warn "minikube not found — cannot enable addon ${addon}."
    return 1
  fi

  # Read the list first: under pipefail, `minikube ... | grep -q` fails when grep exits at
  # the first match, and the addon was enabled again.
  local addons
  addons="$(minikube addons list 2>/dev/null || true)"
  if grep -qE "${addon}.*enabled" <<<"${addons}"; then
    success "${addon} addon is already enabled."
    return 0
  fi

  info "Enabling ${addon} addon..."
  minikube addons enable "${addon}"
  success "${addon} addon enabled."
}

ensure_minikube_addons() {
  local addon
  for addon in "$@"; do
    ensure_minikube_addon "${addon}"
  done
}

has_default_storage_class() {
  local flags
  flags="$(kubectl get storageclass -o jsonpath='{range .items[*]}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}' 2>/dev/null || true)"
  grep -qx "true" <<<"${flags}"
}

# Fallback when the storage-provisioner addon leaves no default StorageClass.
ensure_default_storage_class() {
  local manifest_dir="${1:?manifest dir required}"

  if has_default_storage_class; then
    success "Default StorageClass present."
    return 0
  fi

  warn "No default StorageClass; applying vendored minikube storage-provisioner."
  kubectl apply -f "${manifest_dir}/minikube-storage-provisioner.yaml"
  if ! has_default_storage_class && kubectl get storageclass standard &>/dev/null; then
    kubectl patch storageclass standard \
      -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
  fi
  has_default_storage_class || { error "Could not establish a default StorageClass."; return 1; }
  success "Default StorageClass ready."
}

# Minikube's ingress addon applies ValidatingWebhookConfiguration without caBundle;
# the admission-patch Job fills it once at install. If the webhook is recreated later
# (cluster restart, manual edits), Ingress CREATE/UPDATE fails with x509 unknown authority.
ensure_ingress_admission_webhook_ca() {
  local vwc="ingress-nginx-admission"
  local ns="ingress-nginx"
  local secret="ingress-nginx-admission"

  command -v kubectl >/dev/null 2>&1 || return 0

  if ! kubectl get validatingwebhookconfiguration "${vwc}" >/dev/null 2>&1; then
    info "No ${vwc} webhook (ingress admission validation disabled)."
    return 0
  fi

  local existing
  existing="$(kubectl get validatingwebhookconfiguration "${vwc}" \
    -o jsonpath='{.webhooks[0].clientConfig.caBundle}' 2>/dev/null || true)"
  if [[ -n "${existing}" ]]; then
    success "ingress-nginx admission webhook CA bundle OK."
    return 0
  fi

  if ! kubectl get secret "${secret}" -n "${ns}" >/dev/null 2>&1; then
    warn "Secret ${ns}/${secret} missing; cannot patch ingress admission webhook."
    return 1
  fi

  local ca_b64
  ca_b64="$(kubectl get secret "${secret}" -n "${ns}" -o jsonpath='{.data.ca}')"
  if [[ -z "${ca_b64}" ]]; then
    warn "Secret ${ns}/${secret} has no ca data."
    return 1
  fi

  info "Patching ${vwc} CA bundle (webhook recreated without caBundle)..."
  if kubectl patch validatingwebhookconfiguration "${vwc}" --type=json \
    -p="[{\"op\":\"add\",\"path\":\"/webhooks/0/clientConfig/caBundle\",\"value\":\"${ca_b64}\"}]" \
    >/dev/null 2>&1; then
    success "ingress-nginx admission webhook CA bundle patched."
    return 0
  fi

  kubectl patch validatingwebhookconfiguration "${vwc}" --type=json \
    -p="[{\"op\":\"replace\",\"path\":\"/webhooks/0/clientConfig/caBundle\",\"value\":\"${ca_b64}\"}]"
  success "ingress-nginx admission webhook CA bundle updated."
}

ensure_minikube_platform_addons() {
  local manifest_dir="${1:?manifest dir required}"
  ensure_minikube_addons ingress metrics-server storage-provisioner default-storageclass
  ensure_default_storage_class "${manifest_dir}"
  ensure_ingress_admission_webhook_ca
}
