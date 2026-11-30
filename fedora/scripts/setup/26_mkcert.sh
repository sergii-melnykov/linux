#!/usr/bin/env bash
set -e

echo "🔐 Installing mkcert (local TLS CA for browsers and dev ClusterIssuer)..."

dnf install -y mkcert nss-tools

run_as_dev_user() {
  local dev_user="${SUDO_USER:-}"
  if [[ -z "${dev_user}" || "${dev_user}" == "root" ]]; then
    echo "⚠️  SUDO_USER not set; skipping mkcert -install (run: mkcert -install as your dev user)."
    return 0
  fi
  local user_home
  user_home="$(getent passwd "${dev_user}" | cut -d: -f6)"
  sudo -u "${dev_user}" -H bash -lc 'command -v mkcert >/dev/null && mkcert -install'
  echo "✅ mkcert local CA installed for ${dev_user} (NSS/Chrome/Firefox)."
  echo "💡 For Node on the host: export NODE_EXTRA_CA_CERTS=\"\$(mkcert -CAROOT)/rootCA.pem\""
  echo "   (Optional: add to ${user_home}/.bashrc)"
}

run_as_dev_user

echo "✅ mkcert ready."