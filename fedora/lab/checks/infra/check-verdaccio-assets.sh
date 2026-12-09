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

config = text("ansible/roles/infra/verdaccio/templates/config.yaml.j2")
publishers = text("ansible/roles/infra/verdaccio/files/ensure-publishers.py")
compose = text("ansible/roles/infra/verdaccio/files/compose.yml")
tasks = text("ansible/roles/infra/verdaccio/tasks/main.yml")
caddyfile = text("ansible/roles/infra/caddy/files/Caddyfile")
play = text("ansible/playbooks/infra/main.yml")

for needle in (
    "storage: /verdaccio/storage/data",
    "file: /verdaccio/storage/htpasswd",
    "max_users: -1",
    "url: https://registry.npmjs.org/",
    "access: $all",
    "publish: {{ verdaccio_publishers | join(' ') }}",
    "unpublish: {{ verdaccio_publishers | join(' ') }}",
    "proxy: npmjs",
    "enabled: true",
    "type: stdout",
):
    if config and needle not in config:
        errors.append(f"config.yaml missing {needle!r}")

if config and "$authenticated" in config:
    errors.append("config.yaml.j2 still publishes for every logged-in user")

if config and "url_prefix:" in config:
    errors.append("config.yaml sets url_prefix")

if config and re.search(r"(?m)^\s*listen\s*:", config):
    errors.append("config.yaml sets listen")

for needle in (
    "image: verdaccio/verdaccio:6.11.4",
    "restart: always",
    "verdaccio:/verdaccio/storage",
    "/verdaccio/conf/config.yaml:ro",
    "external: true",
    "name: lab-infra",
):
    if compose and needle not in compose:
        errors.append(f"compose.yml missing {needle!r}")

if compose and (
    "VERDACCIO_PUBLIC_URL=https://npm.lab.local" not in compose
    and "VERDACCIO_PUBLIC_URL: https://npm.lab.local" not in compose
):
    errors.append(
        "compose.yml missing VERDACCIO_PUBLIC_URL=https://npm.lab.local"
    )

if compose and re.search(r"(?m)^\s*ports\s*:", compose):
    errors.append("compose.yml publishes ports")

for needle in (
    "dest: /etc/lab/verdaccio/config.yaml",
    "dest: /etc/lab/verdaccio/compose.yml",
    "docker-compose",
    "/etc/lab/verdaccio/compose.yml",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

if tasks and "apt:" in tasks:
    errors.append("tasks/main.yml contains apt:")

if tasks and "name: docker-compose" in tasks:
    errors.append("tasks/main.yml contains name: docker-compose")

for needle in (
    "ensure-publishers.py",
    "LAB_VERDACCIO_USERS",
    "/etc/lab/verdaccio-publish.env",
    'mode: "0600"',
    "no_log: true",
    "delegate_to: localhost",
    "become: false",
    "lab-smoke",
    "lab-smoke@1.0.0",
    "https://npm.lab.local",
    "NODE_EXTRA_CA_CERTS",
    "npm publish",
    "VERDACCIO_TOKEN_admin",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

for needle in (
    "merge_htpasswd",
    "/verdaccio/storage/htpasswd",
    "secrets.token_hex",
    "VERDACCIO_TOKEN_",
    "https://npm.lab.local/-/user/org.couchdb.user:",
):
    if publishers and needle not in publishers:
        errors.append(f"ensure-publishers.py missing {needle!r}")

if tasks:
    user_at = tasks.find("Ensure Verdaccio publishers")
    publish_at = tasks.find("npm publish")
    if user_at < 0 or publish_at < 0 or user_at > publish_at:
        errors.append("tasks/main.yml publishes before the htpasswd user exists")

if (root / "ansible/roles/infra/verdaccio/files/verdaccio-publish.env").is_file():
    errors.append("verdaccio-publish.env is in git")

for needle in (
    "npm.lab.local {",
    "tls /etc/lab/tls/cert.pem /etc/lab/tls/key.pem",
    "reverse_proxy verdaccio:4873",
    "git.lab.local {",
    "reverse_proxy gitea:3000",
):
    if caddyfile and needle not in caddyfile:
        errors.append(f"Caddyfile missing {needle!r}")

if play:
    tls_at = play.find("\n    - tls\n")
    gitea_at = play.find("\n    - gitea\n")
    caddy_at = play.find("\n    - caddy\n")
    verdaccio_at = play.find("\n    - verdaccio\n")
    if verdaccio_at < 0:
        errors.append("infra.yml does not apply the verdaccio role")
    if min(tls_at, gitea_at, caddy_at) < 0 or not (
        tls_at < gitea_at < caddy_at < verdaccio_at
    ):
        errors.append("infra.yml role order is not tls, gitea, caddy, verdaccio")

if not errors:
    import importlib.util

    module_path = root / "ansible/roles/infra/verdaccio/files/ensure-publishers.py"
    spec = importlib.util.spec_from_file_location("ensure_publishers", module_path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    merged, added = module.merge_htpasswd(
        "guest:$2b$guest\n",
        {"admin": "hashed-admin"},
    )
    if added != ["admin"]:
        errors.append(f"merge_htpasswd added {added}")
    if "guest:$2b$guest" not in merged or "admin:hashed-admin" not in merged:
        errors.append(f"merge_htpasswd dropped a line: {merged!r}")
    again, added_again = module.merge_htpasswd(merged, {"admin": "other"})
    if added_again or again != merged:
        errors.append("merge_htpasswd replaced an existing user")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("verdaccio assets ok")
PY
