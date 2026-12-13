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

compose = text("ansible/roles/infra/zot/files/compose.yml")
config = text("ansible/roles/infra/zot/files/config.json")
tasks = text("ansible/roles/infra/zot/tasks/main.yml")
caddyfile = text("ansible/roles/infra/caddy/files/Caddyfile")
play = text("ansible/playbooks/infra/main.yml")

for needle in (
    "image: ghcr.io/project-zot/zot:v2.1.23",
    "restart: always",
    "/etc/zot/config.json",
    "/var/lib/zot",
    "external: true",
    "name: lab-infra",
):
    if compose and needle not in compose:
        errors.append(f"compose.yml missing {needle!r}")

if compose and "/etc/lab/zot/htpasswd:/etc/zot/htpasswd:ro" not in compose:
    errors.append("compose.yml does not mount the htpasswd file")

if compose and re.search(r"(?m)^\s*ports\s*:", compose):
    errors.append("compose.yml publishes ports")

if config and not re.search(r"distSpecVersion[\s\S]{0,40}1\.1\.1", config):
    errors.append("config.json missing distSpecVersion 1.1.1")

if config and not re.search(r"rootDirectory[\s\S]{0,40}/var/lib/zot", config):
    errors.append("config.json missing rootDirectory /var/lib/zot")

if config and not re.search(r'"address"\s*:\s*"0\.0\.0\.0"', config):
    errors.append("config.json missing http address 0.0.0.0")

if config and not re.search(r'"port"\s*:\s*"?5000"?\b', config):
    errors.append("config.json missing http port 5000")

if config and not re.search(
    r'sync[\s\S]{0,300}enable"\s*:\s*"?true', config
):
    errors.append("config.json missing extensions.sync enable true")

if config and not re.search(r'"search"\s*:\s*\{\s*"enable"\s*:\s*true', config):
    errors.append("config.json missing extensions.search enable true")

if config and not re.search(r'"ui"\s*:\s*\{\s*"enable"\s*:\s*true', config):
    errors.append("config.json missing extensions.ui enable true")

for needle in (
    "https://index.docker.io",
    "https://ghcr.io",
    "https://mcr.microsoft.com",
):
    if config and needle not in config:
        errors.append(f"config.json missing {needle!r}")

if config and len(re.findall(r'onDemand"\s*:\s*"?true', config)) < 2:
    errors.append("config.json missing onDemand true on both registries")

if config and not re.search(r'tlsVerify"\s*:\s*"?true', config):
    errors.append("config.json missing tlsVerify true")

if config and not re.search(r'anonymousPolicy"\s*:\s*\[[^\]]*read', config):
    errors.append("config.json missing anonymousPolicy read")

if config and "defaultPolicy" in config:
    errors.append("config.json contains defaultPolicy")

if config and '"path": "/etc/zot/htpasswd"' not in config:
    errors.append("config.json missing htpasswd path /etc/zot/htpasswd")

if config and '"adminPolicy"' not in config:
    errors.append("config.json missing adminPolicy")

if config and '"lab"' not in config:
    errors.append("config.json missing the lab group")

if config and not re.search(
    r'"http"\s*:\s*\{[^}]*"accessControl"', config
):
    errors.append("config.json accessControl is not under http")

for needle in (
    "pollInterval",
    "credentialsFile",
    "onDemandInBackground",
    "stream",
    "create",
    "update",
    "delete",
):
    if config and needle in config:
        errors.append(f"config.json contains {needle!r}")

if config and '"auth"' not in config:
    errors.append("config.json missing htpasswd auth")

if config and re.search(r'"tls"\s*:', config):
    errors.append("config.json contains a tls key")

for needle in (
    "dest: /etc/lab/zot/compose.yml",
    "dest: /etc/lab/zot/config.json",
    "docker-compose",
    "/etc/lab/zot/compose.yml",
    "ensure-admin.py",
    "LAB_ZOT_USERS",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

if tasks and "apt:" in tasks:
    errors.append("tasks/main.yml contains apt:")

if tasks and "name: docker-compose" in tasks:
    errors.append("tasks/main.yml contains name: docker-compose")

if tasks:
    admin_at = tasks.find("Ensure Zot admin")
    start_at = tasks.find("name: Start Zot")
    if admin_at < 0 or start_at < 0 or admin_at > start_at:
        errors.append("tasks/main.yml starts Zot before the admin htpasswd exists")

for needle in (
    "zot.lab.local {",
    "tls /etc/lab/tls/cert.pem /etc/lab/tls/key.pem",
    "reverse_proxy zot:5000",
    "git.lab.local {",
    "reverse_proxy gitea:3000",
    "npm.lab.local {",
    "reverse_proxy verdaccio:4873",
    "cargo.lab.local {",
    "reverse_proxy kellnr:8000",
):
    if caddyfile and needle not in caddyfile:
        errors.append(f"Caddyfile missing {needle!r}")

if play:
    tls_at = play.find("\n    - tls\n")
    gitea_at = play.find("\n    - gitea\n")
    caddy_at = play.find("\n    - caddy\n")
    verdaccio_at = play.find("\n    - verdaccio\n")
    kellnr_at = play.find("\n    - kellnr\n")
    zot_at = play.find("\n    - zot\n")
    if zot_at < 0:
        errors.append("infra.yml does not apply the zot role")
    if min(tls_at, gitea_at, caddy_at, verdaccio_at, kellnr_at) < 0 or not (
        tls_at < gitea_at < caddy_at < verdaccio_at < kellnr_at < zot_at
    ):
        errors.append(
            "infra.yml role order is not tls, gitea, caddy, verdaccio, kellnr, zot"
        )

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("zot assets ok")
PY
