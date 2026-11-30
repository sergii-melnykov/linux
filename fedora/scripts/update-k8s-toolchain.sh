#!/usr/bin/env bash
# Upgrade Docker, mise (global pinned tools), and k3s.
# kubectl / Helm / Minikube / helmfile / helm-diff come from mise (config/mise-global.toml).
set -euo pipefail

if [[ "${EUID:-}" -ne 0 ]]; then
    echo "Run with sudo: sudo bash scripts/update-k8s-toolchain.sh"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETUP_DIR="${SCRIPT_DIR}/setup"

declare -A VERSION_BEFORE VERSION_AFTER

log() { echo ""; echo "==> $*"; }

version_na() { echo "n/a"; }

capture_docker() {
    docker --version 2>/dev/null | sed -nE 's/.*version ([^,]+).*/\1/p' || version_na
}

mise_user_shell() {
    local cmd="$1"
    if [[ -n "${SUDO_USER:-}" ]]; then
        sudo -u "${SUDO_USER}" -H bash -lc "
set +e
export PATH=\"\$HOME/.local/bin:\$PATH\"
eval \"\$(mise activate bash)\" 2>/dev/null
${cmd}
"
    elif command -v mise >/dev/null 2>&1; then
        bash -lc "
set +e
export PATH=\"\$HOME/.local/bin:\$PATH\"
eval \"\$(mise activate bash)\" 2>/dev/null
${cmd}
"
    else
        version_na
    fi
}

capture_mise() {
    if command -v mise >/dev/null 2>&1; then
        mise --version 2>/dev/null | head -n1 | tr -d '[:space:]' || version_na
    else
        mise_user_shell 'mise --version 2>/dev/null | head -n1 | tr -d "[:space:]"' | tr -d '[:space:]' || version_na
    fi
}

capture_tilt_mise() {
    local out
    out="$(mise_user_shell 'tilt version 2>/dev/null | head -n1')"
    if [[ -n "${out}" ]]; then
        echo "${out}"
    else
        version_na
    fi
}

capture_kubectl() {
    local out
    out="$(mise_user_shell 'kubectl version --client 2>/dev/null | sed -nE "s/^Client Version: (.*)\$/\1/p"')"
    if [[ -n "${out}" ]]; then
        echo "${out}"
    else
        version_na
    fi
}

capture_minikube() {
    local out
    out="$(mise_user_shell 'minikube version 2>/dev/null | sed -nE "s/^minikube version: (v[^ ]+).*/\1/p"')"
    if [[ -n "${out}" ]]; then
        echo "${out}"
    else
        version_na
    fi
}

capture_helm() {
    local out
    out="$(mise_user_shell 'helm version --short 2>/dev/null')"
    if [[ -n "${out}" ]]; then
        echo "${out}"
    else
        version_na
    fi
}

capture_helm_diff() {
    local out
    out="$(mise_user_shell 'helm plugin list 2>/dev/null | awk "\$1 == \"diff\" { print \$2; exit }"')"
    if [[ -n "${out}" ]]; then
        echo "${out}"
    else
        version_na
    fi
}

capture_helmfile() {
    local out
    out="$(mise_user_shell 'helmfile --version 2>/dev/null | sed -nE "s/^helmfile version ([^ ]+).*/\1/p"')"
    if [[ -n "${out}" ]]; then
        echo "${out}"
    else
        version_na
    fi
}

capture_k3s() {
    if command -v k3s >/dev/null 2>&1; then
        k3s --version 2>/dev/null | head -n1 | sed -nE 's/^k3s version ([^ ]+).*/\1/p' || version_na
    else
        version_na
    fi
}

snapshot_versions() {
    local slot="$1"
    if [[ "${slot}" == "before" ]]; then
        local -n versions=VERSION_BEFORE
    else
        local -n versions=VERSION_AFTER
    fi
    versions[docker]="$(capture_docker)"
    versions[kubectl]="$(capture_kubectl)"
    versions[minikube]="$(capture_minikube)"
    versions[mise]="$(capture_mise)"
    versions[tilt-mise]="$(capture_tilt_mise)"
    versions[helm]="$(capture_helm)"
    versions[helm-diff]="$(capture_helm_diff)"
    versions[helmfile]="$(capture_helmfile)"
    versions[k3s]="$(capture_k3s)"
}

print_summary_table() {
    local names=(
        docker
        kubectl
        minikube
        mise
        tilt-mise
        helm
        helm-diff
        helmfile
        k3s
    )
    local labels=(
        "Docker Engine"
        "kubectl"
        "Minikube"
        "mise"
        "Tilt (mise shim)"
        "Helm"
        "Helm plugin: diff"
        "helmfile"
        "k3s"
    )

    log "Summary"
    echo ""
    printf '%-22s %-26s %-26s %s\n' 'Package' 'Before' 'After' 'Changed'
    printf '%-22s %-26s %-26s %s\n' '----------------------' '--------------------------' '--------------------------' '-------'

    local i name before after changed
    for i in "${!names[@]}"; do
        name="${names[$i]}"
        before="${VERSION_BEFORE[$name]}"
        after="${VERSION_AFTER[$name]}"
        if [[ "${before}" == "${after}" ]]; then
            changed="—"
        elif [[ "${before}" == "n/a" && "${after}" != "n/a" ]]; then
            changed="new"
        elif [[ "${before}" != "n/a" && "${after}" == "n/a" ]]; then
            changed="removed"
        else
            changed="yes"
        fi
        printf '%-22s %-26s %-26s %s\n' "${labels[$i]}" "${before}" "${after}" "${changed}"
    done
    echo ""
    echo "k3s upgraded? Restart when ready: sudo systemctl restart k3s"
    echo "Minikube? Recreate cluster for new Kubernetes: minikube delete && minikube start"
    echo "Pin bumps for kubectl/helm/minikube/helmfile: edit config/mise-global.toml, then re-run this script."
}

update_docker() {
    log "Docker Engine (docker-ce repo)"
    dnf install -y dnf-plugins-core
    if [[ ! -f /etc/yum.repos.d/docker-ce.repo ]]; then
        dnf config-manager addrepo --overwrite --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
    fi
    dnf makecache -y
    dnf upgrade -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
}

update_mise() {
    log "mise (global dev tools)"
    bash "${SETUP_DIR}/10_mise.sh"
    if [[ -n "${SUDO_USER:-}" ]]; then
        sudo -u "${SUDO_USER}" -H bash -lc '
set -e
export PATH="$HOME/.local/bin:$PATH"
eval "$(mise activate bash)"
mise upgrade -y 2>/dev/null || mise install -u
# postinstall runs only when Helm is freshly installed; ensure diff for existing pins
helm plugin list 2>/dev/null | awk '\''$1 == "diff" { found = 1 } END { exit !found }'\'' \
  || helm plugin install https://github.com/databus23/helm-diff --verify=false
'
    fi
}

remove_legacy_host_bins() {
    log "Remove legacy host copies that shadow mise shims"
    rm -f /usr/local/bin/kubectl /usr/local/bin/minikube /usr/local/bin/helm /usr/local/bin/helmfile
    dnf remove -y kubectl helm 2>/dev/null || true
    rm -f /etc/yum.repos.d/kubernetes.repo
}

update_k3s() {
    log "k3s (binary only; cluster not restarted)"
    K3S_RESOLV_CONF="${K3S_RESOLV_CONF:-/run/systemd/resolve/resolv.conf}"
    K3S_NODE_NAME="${K3S_NODE_NAME:-k3s-home}"
    K3S_EXEC_ARGS="server --node-name=${K3S_NODE_NAME} --disable=traefik --write-kubeconfig-mode=644 --resolv-conf=${K3S_RESOLV_CONF}"
    curl -sfL https://get.k3s.io | \
        INSTALL_K3S_SKIP_START=true \
        INSTALL_K3S_SKIP_ENABLE=true \
        INSTALL_K3S_EXEC="${K3S_EXEC_ARGS}" \
        sh -s - || echo "k3s install skipped (not previously installed)"
}

log "K8s toolchain update"

snapshot_versions before

update_docker
update_mise
remove_legacy_host_bins
update_k3s

snapshot_versions after

print_summary_table
