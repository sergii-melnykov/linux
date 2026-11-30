#!/usr/bin/env bash
set -e

echo "🔧 Installing mise (global Kubernetes dev toolchain)..."

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FEDORA_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
CONFIG_SRC="${FEDORA_DIR}/config/mise-global.toml"

if [[ ! -f "${CONFIG_SRC}" ]]; then
    echo "Error: ${CONFIG_SRC} not found"
    exit 1
fi

install_mise_for_user() {
    local username="$1"
    local user_home="$2"

    echo "Installing mise for user: ${username} (Home: ${user_home})"

    sudo -u "${username}" bash -c "curl -fsSL https://mise.run | sh"

    local bashrc="${user_home}/.bashrc"
    if [[ -f "${bashrc}" ]]; then
        if ! grep -q "# mise: shell activation" "${bashrc}" 2>/dev/null; then
            cat >>"${bashrc}" <<'EOF'

# mise: shell activation
export PATH="$HOME/.local/bin:$PATH"
eval "$(mise activate bash)"
EOF
            chown "${username}:${username}" "${bashrc}"
        fi
    else
        echo "⚠️  No .bashrc at ${bashrc}; add mise activate manually."
    fi

    local mise_config_dir="${user_home}/.config/mise"
    mkdir -p "${mise_config_dir}"
    install -m 0644 -o "${username}" -g "${username}" "${CONFIG_SRC}" "${mise_config_dir}/config.toml"

    local fedora_dev_dir="${user_home}/.local/share/fedora-dev"
    local dev_src="${FEDORA_DIR}/scripts/dev"
    # Symlink instead of copying: edits in the repo apply immediately, no drift or stale files.
    # An older install left a plain directory of copies there; replace it.
    mkdir -p "$(dirname "${fedora_dev_dir}")"
    if [[ -d "${fedora_dev_dir}" && ! -L "${fedora_dev_dir}" ]]; then
        rm -rf "${fedora_dev_dir}"
    fi
    ln -sfn "${dev_src}" "${fedora_dev_dir}"
    chown -h "${username}:${username}" "${fedora_dev_dir}"

    echo "Running mise install for ${username}..."
    sudo -u "${username}" -H bash -lc '
set -e
export PATH="$HOME/.local/bin:$PATH"
eval "$(mise activate bash)"
mise install
mise --version
command -v node >/dev/null && node --version
command -v pnpm >/dev/null && pnpm --version
command -v yarn >/dev/null && yarn --version
command -v ctlptl >/dev/null && ctlptl version
'
}

if [[ -n "${SUDO_USER:-}" ]]; then
    USER_HOME="$(getent passwd "${SUDO_USER}" | cut -d: -f6)"
    install_mise_for_user "${SUDO_USER}" "${USER_HOME}"
else
    echo "⚠️  SUDO_USER not set. Installing for root (not recommended for development environments)..."
    install_mise_for_user "root" "${HOME}"
fi

echo "✅ mise installed with global tools (node, pnpm, yarn, python, ctlptl, kubectl, helm, helmfile, minikube). Tilt and repo pins come from each repo's mise.toml."
echo "💡 Shared Minikube: mise run cluster:ensure  |  mise run cluster:status"
echo "💡 Open a new shell or: source ~/.bashrc"