#!/usr/bin/env bash
set -euo pipefail

LAB_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${LAB_DIR}" <<'PY'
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

caddyfile = text("ansible/roles/infra/caddy/files/Caddyfile")
compose = text("ansible/roles/infra/caddy/files/compose.yml")
tasks = text("ansible/roles/infra/caddy/tasks/main.yml")
play = text("ansible/playbooks/infra/main.yml")

for needle in (
    "git.lab.local {",
    "tls /etc/lab/tls/cert.pem /etc/lab/tls/key.pem",
    "reverse_proxy gitea:3000",
):
    if caddyfile and needle not in caddyfile:
        errors.append(f"Caddyfile missing {needle!r}")

for needle in (
    "image: caddy:2.11.7-alpine",
    '"80:80"',
    '"443:443"',
    "/etc/lab/caddy:/etc/caddy:ro",
    "/etc/lab/tls:/etc/lab/tls:ro",
    "external: true",
    "name: lab-infra",
):
    if compose and needle not in compose:
        errors.append(f"caddy compose.yml missing {needle!r}")

if compose and "2019:2019" in compose:
    errors.append("caddy compose.yml publishes the admin port")

for needle in (
    "dest: /etc/lab/caddy/Caddyfile",
    "dest: /etc/lab/caddy/compose.yml",
    "docker-compose",
    "/etc/lab/caddy/compose.yml",
    "register: caddyfile",
    "when: caddyfile.changed",
    "reload",
    "--config",
    "/etc/caddy/Caddyfile",
):
    if tasks and needle not in tasks:
        errors.append(f"caddy tasks missing {needle!r}")

if play:
    tls_at = play.find("\n    - tls\n")
    gitea_at = play.find("\n    - gitea\n")
    caddy_at = play.find("\n    - caddy\n")
    if caddy_at < 0:
        errors.append("infra.yml does not apply the caddy role")
    if min(tls_at, gitea_at) < 0 or not (tls_at < gitea_at < caddy_at):
        errors.append("infra.yml role order is not tls, gitea, caddy")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("caddy assets ok")
PY
