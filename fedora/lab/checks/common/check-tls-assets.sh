#!/usr/bin/env bash
set -euo pipefail

LAB_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${LAB_DIR}" <<'PY'
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
errors = []

def need(path, needle):
    text = (root / path).read_text()
    if needle not in text:
        errors.append(f"{path} missing {needle!r}")

for needle in (
    "infra-vm ansible_host=192.168.130.10",
    "apps-vm ansible_host=192.168.130.20",
):
    need("ansible/inventory.ini", needle)

for needle in (
    ".local/share/lab/tls",
    "subjectAltName",
    "become: false",
    "-cert-file",
    "-key-file",
    "git.lab.local",
    "npm.lab.local",
    "cargo.lab.local",
    "zot.lab.local",
    "nadom.lab.local",
    "notebook.lab.local",
    "path: /etc/hosts",
    '# {mark} lab.local',
    "192.168.130.10 git.lab.local npm.lab.local cargo.lab.local zot.lab.local",
    "192.168.130.20 nadom.lab.local notebook.lab.local",
):
    need("ansible/playbooks/host/mkcert.yml", needle)

for needle in (
    "path: /etc/lab/tls",
    "dest: /etc/lab/tls/cert.pem",
    'mode: "0644"',
    "dest: /etc/lab/tls/key.pem",
    'mode: "0600"',
    "dest: /etc/lab/tls/rootCA.pem",
):
    need("ansible/roles/common/tls/tasks/main.yml", needle)

for play in ("ansible/playbooks/infra/main.yml", "ansible/playbooks/apps/main.yml"):
    text = (root / play).read_text()
    if "\n    - tls\n" not in text and "\n  - tls\n" not in text:
        errors.append(f"{play} does not apply the tls role")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("tls assets ok")
PY
