#!/usr/bin/env bash
# Upgrade Docker, kubectl, Minikube, Helm (+ plugins), mise (global dev tools), and k3s to latest stable.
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

capture_kubectl() {
    kubectl version --client 2>/dev/null | sed -nE 's/^Client Version: (.*)$/\1/p' || version_na
}

capture_minikube() {
    minikube version 2>/dev/null | sed -nE 's/^minikube version: (v[^ ]+).*/\1/p' || version_na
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

capture_helm() {
    helm version --short 2>/dev/null || version_na
}

capture_helm_diff() {
    local v
    v="$(helm plugin list 2>/dev/null | awk '$1 == "diff" { print $2; exit }')"
    if [[ -n "${v}" ]]; then
        echo "${v}"
    else
        version_na
    fi
}

capture_helmfile() {
    if command -v helmfile >/dev/null 2>&1; then
        helmfile --version 2>/dev/null | sed -nE 's/^helmfile version ([^ ]+).*/\1/p' || version_na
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
}

k8s_stable_minor() {
    local ver
    ver="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
    echo "v$(sed -E 's/^v([0-9]+\.[0-9]+).*/\1/' <<<"${ver}")"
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

update_kubectl() {
    log "kubectl"
    local track ver arch tmp
    track="$(k8s_stable_minor)"
    cat <<EOF >/etc/yum.repos.d/kubernetes.repo
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/${track}/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/${track}/rpm/repodata/repomd.xml.key
EOF
    dnf makecache -y
    dnf upgrade -y kubectl 2>/dev/null || dnf install -y kubectl

    ver="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
    arch="$(uname -m)"
    case "${arch}" in
        x86_64) arch="amd64" ;;
        aarch64) arch="arm64" ;;
    esac
    tmp="$(mktemp)"
    curl -fsSL -o "${tmp}" "https://dl.k8s.io/release/${ver}/bin/linux/${arch}/kubectl"
    chmod +x "${tmp}"
    install -m 0755 "${tmp}" /usr/local/bin/kubectl
    rm -f "${tmp}"
}

update_minikube() {
    log "Minikube"
    bash "${SETUP_DIR}/14_minikube.sh"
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
'
    fi
}

update_helm() {
    log "Helm"
    dnf upgrade -y helm 2>/dev/null || true
    local tmp_dir
    tmp_dir="$(mktemp -dt helm-installer-XXXXXX)"
    curl -fsSL -o "${tmp_dir}/get_helm.sh" https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-4
    chmod 700 "${tmp_dir}/get_helm.sh"
    "${tmp_dir}/get_helm.sh"
    rm -rf "${tmp_dir}"
}

update_helm_plugins() {
    log "Helm plugins (diff)"
    # Helm 4 requires signed .prov for git URL installs; release tarball works with --verify=false.
    if helm plugin list 2>/dev/null | grep -q '^diff'; then
        helm plugin uninstall diff
    fi
    helm plugin install https://github.com/databus23/helm-diff --verify=false
}

update_helmfile() {
    log "helmfile"
    if ! command -v curl >/dev/null 2>&1; then
        dnf install -y curl
    fi
    local latest_tag version arch tmp_dir url
    latest_tag="$(curl -fsSL https://api.github.com/repos/helmfile/helmfile/releases/latest \
        | sed -nE 's/^[[:space:]]*"tag_name"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' | head -n1)"
    [[ -n "${latest_tag}" ]] || { echo "Could not resolve latest helmfile release"; exit 1; }
    version="${latest_tag#v}"
    arch="$(uname -m)"
    case "${arch}" in
        x86_64|amd64)  arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        *) echo "Unsupported arch: ${arch}"; exit 1 ;;
    esac
    tmp_dir="$(mktemp -dt helmfile-XXXXXX)"
    url="https://github.com/helmfile/helmfile/releases/download/v${version}/helmfile_${version}_linux_${arch}.tar.gz"
    curl -fsSL -o "${tmp_dir}/helmfile.tar.gz" "${url}"
    tar -xzf "${tmp_dir}/helmfile.tar.gz" -C "${tmp_dir}"
    install -m 0755 "${tmp_dir}/helmfile" /usr/local/bin/helmfile
    rm -rf "${tmp_dir}"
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
update_kubectl
update_minikube
update_mise
update_helm
update_helm_plugins
update_helmfile
update_k3s

snapshot_versions after

print_summary_table