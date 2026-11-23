#!/usr/bin/env bash
set -e

echo "☸️  Installing kubectl..."

K8S_STABLE="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
K8S_REPO_TRACK="v$(sed -E 's/^v([0-9]+\.[0-9]+).*/\1/' <<<"${K8S_STABLE}")"

cat <<EOF > /etc/yum.repos.d/kubernetes.repo
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/${K8S_REPO_TRACK}/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/${K8S_REPO_TRACK}/rpm/repodata/repomd.xml.key
EOF

dnf install -y kubectl

ARCH="$(uname -m)"
case "${ARCH}" in
    x86_64) ARCH="amd64" ;;
    aarch64) ARCH="arm64" ;;
esac
curl -fsSL -o /usr/local/bin/kubectl \
    "https://dl.k8s.io/release/${K8S_STABLE}/bin/linux/${ARCH}/kubectl"
chmod 0755 /usr/local/bin/kubectl

echo "✅ kubectl installed successfully."
