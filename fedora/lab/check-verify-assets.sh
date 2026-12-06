#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

python3 - "${SCRIPT_DIR}" <<'PY'
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
errors = []

def text(path):
    file = root / path
    if not file.is_file():
        errors.append(f"{path} missing")
        return ""
    return file.read_text()

script = text("verify.sh")
readme = text("../README.md")

for needle in (
    "set -euo pipefail",
    "Run as the login user, not root.",
    "getent hosts",
    "INFRA_IP=192.168.130.10",
    "APPS_IP=192.168.130.20",
    "git.lab.local",
    "npm.lab.local",
    "cargo.lab.local",
    "zot.lab.local",
    "nadom.lab.local",
    "notebook.lab.local",
    ".local/share/lab/tls/rootCA.pem",
    "https://git.lab.local/",
    "https://npm.lab.local/",
    "https://cargo.lab.local/api/v1/health",
    "https://zot.lab.local/v2/",
    "BatchMode=yes",
    "id_ed25519",
    "/etc/rancher/k3s/k3s.yaml",
    "https://${APPS_IP}:6443",
    "kubectl --kubeconfig",
    "get nodes",
    "mktemp",
    "/etc/lab/nadom/compose.yml",
    "/etc/lab/notebook/compose.yml",
    "/etc/lab/nadom.env",
    "/etc/lab/notebook.env",
    "docker-compose --env-file",
    "config --services",
    "com.docker.compose.service",
    ".State.Status",
    "rclone lsf",
    "--files-only",
    "--config /etc/lab/backup/rclone.conf",
    "r2:lab-backup/lab/${role}",
    "check_backup infra",
    "check_backup apps",
    "lab verify ok",
):
    if script and needle not in script:
        errors.append(f"verify.sh missing {needle!r}")

for needle in (
    "rclone sync",
    "rclone delete",
    "rclone purge",
    "--delete",
    "nadom-php",
    "notebook-next",
    "APP_TAG",
    "~/.kube",
    "secret_access_key",
):
    if script and needle in script:
        errors.append(f"verify.sh contains {needle!r}")

for needle in (
    "bash lab/verify.sh",
    "https://192.168.130.20:6443",
    "/etc/lab/nadom/compose.yml",
    "/etc/lab/notebook/compose.yml",
    "r2:lab-backup/lab/infra",
    "r2:lab-backup/lab/apps",
    "It does not start a backup.",
    "The dashboard move is still manual. Phase 10 is not done.",
):
    if readme and needle not in readme:
        errors.append(f"README.md missing {needle!r}")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("verify assets ok")
PY
