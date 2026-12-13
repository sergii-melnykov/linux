#!/usr/bin/env bash
set -euo pipefail

LAB_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${LAB_DIR}" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
errors = []

def text(path):
    file = root / path
    if not file.is_file():
        errors.append(f"{path} missing")
        return ""
    return file.read_text()

registries = text("ansible/roles/apps/k3s/files/registries.yaml")
server_config = text("ansible/roles/apps/k3s/files/config.yaml")
pull = text("ansible/roles/apps/k3s/files/zot-pull.yaml")
tasks = text("ansible/roles/apps/k3s/tasks/main.yml")
play = text("ansible/playbooks/apps/main.yml")

for needle in (
    '  docker.io:\n    endpoint:\n      - "https://zot.lab.local"\n',
    '  ghcr.io:\n    endpoint:\n      - "https://zot.lab.local"\n',
    '  git.lab.local:\n    endpoint:\n      - "https://git.lab.local"\n',
    '  "zot.lab.local":\n    tls:\n      ca_file: /etc/lab/tls/rootCA.pem\n',
    '  "git.lab.local":\n    tls:\n      ca_file: /etc/lab/tls/rootCA.pem\n',
):
    if registries and needle not in registries:
        errors.append(f"registries.yaml missing {needle!r}")

for needle in ("auth:", "insecure_skip_verify"):
    if registries and needle in registries:
        errors.append(f"registries.yaml contains {needle!r}")

if server_config and "tls-san: 192.168.130.20" not in server_config:
    errors.append("config.yaml missing tls-san 192.168.130.20")

if server_config and "--disable=traefik" in server_config:
    errors.append("config.yaml disables traefik")

for needle in (
    "path: /etc/rancher/k3s",
    "dest: /etc/rancher/k3s/registries.yaml",
    "dest: /etc/rancher/k3s/config.yaml",
    "certificate",
    "rotate",
    "- stop",
    "- start",
    "192.168.130.20' not in",
    "set -o pipefail",
    "https://get.k3s.io",
    "INSTALL_K3S_VERSION=v1.37.3+k3s1",
    "executable: /bin/bash",
    "creates: /usr/local/bin/k3s",
    "systemctl",
    "restart",
    "registries_file.changed",
    "k3s_binary.stat.exists",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

if tasks:
    registries_at = tasks.find("dest: /etc/rancher/k3s/registries.yaml")
    config_at = tasks.find("dest: /etc/rancher/k3s/config.yaml")
    install_at = tasks.find("https://get.k3s.io")
    if registries_at < 0 or install_at < 0 or registries_at > install_at:
        errors.append("tasks/main.yml copies registries.yaml after the installer")
    if config_at < 0 or install_at < 0 or config_at > install_at:
        errors.append("tasks/main.yml copies config.yaml after the installer")
    if tasks.count("192.168.130.20' not in") < 3:
        errors.append("stop, rotate, and start are not all conditional on the missing SAN")

for needle in ("--disable=traefik", "ingress-nginx", "INSTALL_K3S_EXEC"):
    if tasks and needle in tasks:
        errors.append(f"tasks/main.yml contains {needle!r}")

for needle in (
    "path: /etc/hosts",
    'marker: "# {mark} lab.local"',
    "192.168.130.10 git.lab.local npm.lab.local cargo.lab.local zot.lab.local",
    "dest: /etc/rancher/k3s/zot-pull.yaml",
    "--ignore-not-found",
    "--for=jsonpath={.status.phase}=Succeeded",
    "pod/zot-pull",
    "--timeout=180s",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

if tasks:
    delete_at = tasks.find("--ignore-not-found")
    apply_at = tasks.find("\n      - apply\n")
    if delete_at < 0 or apply_at < 0 or delete_at > apply_at:
        errors.append("tasks/main.yml deletes the smoke pod after apply")

for needle in (
    "name: zot-pull",
    "restartPolicy: Never",
    "image: docker.io/library/busybox:1.36.1",
    'command: ["true"]',
):
    if pull and needle not in pull:
        errors.append(f"zot-pull.yaml missing {needle!r}")

if pull and "imagePullSecrets" in pull:
    errors.append("zot-pull.yaml contains imagePullSecrets")

ci_access = text("ansible/roles/apps/k3s/templates/ci-access.yaml.j2")
runner_kube = text("ansible/roles/apps/k3s/templates/runner-kubeconfig.j2")
cnpg = text("ansible/roles/apps/k3s/templates/cnpg-operator.yaml.j2")
group_vars = text("ansible/group_vars/all.yml")

# CI is admin only inside listed app namespaces, never cluster-admin.
for needle in (
    "kind: ServiceAccount",
    "name: lab-ci",
    "type: kubernetes.io/service-account-token",
    "kind: RoleBinding",
    "for app in lab_k3s_apps",
    "app ~ '-staging'",
    "pod-security.kubernetes.io/enforce: baseline",
):
    if ci_access and needle not in ci_access:
        errors.append(f"ci-access.yaml.j2 missing {needle!r}")

if ci_access and re.search(r"(?m)^kind: ClusterRoleBinding", ci_access):
    errors.append("ci-access.yaml.j2 binds lab-ci cluster-wide")

if ci_access and re.search(r"(?m)^\s*name: cluster-admin", ci_access):
    errors.append("ci-access.yaml.j2 references cluster-admin")

if runner_kube and "token:" not in runner_kube:
    errors.append("runner-kubeconfig.j2 does not use the lab-ci token")

for needle in ("client-certificate", "client-key"):
    if runner_kube and needle in runner_kube:
        errors.append(f"runner-kubeconfig.j2 contains {needle!r}")

if tasks and "k3s.yaml" in tasks:
    errors.append("tasks/main.yml reads the k3s admin kubeconfig")

for needle in (
    "dest: /etc/lab/runner/kubeconfig",
    "src: runner-kubeconfig.j2",
    "src: ci-access.yaml.j2",
    "src: cnpg-operator.yaml.j2",
    "/var/lib/rancher/k3s/server/manifests/cnpg-operator.yaml",
    "when: runner_kubeconfig.changed",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

for needle in ("kind: HelmChart", "targetNamespace: cnpg-system", "lab_cnpg_chart_version"):
    if cnpg and needle not in cnpg:
        errors.append(f"cnpg-operator.yaml.j2 missing {needle!r}")

for needle in ("lab_k3s_apps:", "lab_cnpg_chart_version:"):
    if group_vars and needle not in group_vars:
        errors.append(f"group_vars/all.yml missing {needle!r}")

if play:
    tls_at = play.find("\n    - tls\n")
    k3s_at = play.find("\n    - k3s\n")
    if k3s_at < 0:
        errors.append("apps.yml does not apply the k3s role")
    elif tls_at < 0 or tls_at > k3s_at:
        errors.append("apps.yml role order is not tls, k3s")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("k3s assets ok")
PY
