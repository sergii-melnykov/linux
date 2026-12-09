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

compose = text("ansible/roles/infra/kellnr/files/compose.yml")
tasks = text("ansible/roles/infra/kellnr/tasks/main.yml")
access = text("ansible/roles/infra/kellnr/files/ensure-access.py")
caddyfile = text("ansible/roles/infra/caddy/files/Caddyfile")
play = text("ansible/playbooks/infra/main.yml")
cargo = text("cargo/config.toml")

for needle in (
    "image: ghcr.io/kellnr/kellnr:7.5.0",
    "restart: always",
    "kellnr:/var/lib/kellnr",
    "external: true",
    "name: lab-infra",
):
    if compose and needle not in compose:
        errors.append(f"compose.yml missing {needle!r}")

if compose and (
    "KELLNR_ORIGIN__HOSTNAME=cargo.lab.local" not in compose
    and "KELLNR_ORIGIN__HOSTNAME: cargo.lab.local" not in compose
):
    errors.append(
        "compose.yml missing KELLNR_ORIGIN__HOSTNAME=cargo.lab.local"
    )

if compose and (
    "KELLNR_ORIGIN__PORT=443" not in compose
    and 'KELLNR_ORIGIN__PORT: "443"' not in compose
    and "KELLNR_ORIGIN__PORT: '443'" not in compose
    and "KELLNR_ORIGIN__PORT: 443" not in compose
):
    errors.append("compose.yml missing KELLNR_ORIGIN__PORT=443")

if compose and (
    "KELLNR_ORIGIN__PROTOCOL=https" not in compose
    and "KELLNR_ORIGIN__PROTOCOL: https" not in compose
):
    errors.append("compose.yml missing KELLNR_ORIGIN__PROTOCOL=https")

if compose and (
    "KELLNR_PROXY__ENABLED=true" not in compose
    and 'KELLNR_PROXY__ENABLED: "true"' not in compose
    and "KELLNR_PROXY__ENABLED: 'true'" not in compose
    and "KELLNR_PROXY__ENABLED: true" not in compose
):
    errors.append("compose.yml missing KELLNR_PROXY__ENABLED=true")

if compose and (
    "env_file" not in compose or "/etc/lab/kellnr.env" not in compose
):
    errors.append(
        "compose.yml missing env_file reference to /etc/lab/kellnr.env"
    )

if compose and re.search(r"(?m)^\s*ports\s*:", compose):
    errors.append("compose.yml publishes ports")

if compose and "KELLNR_REGISTRY__AUTH_REQUIRED" in compose:
    errors.append("compose.yml contains KELLNR_REGISTRY__AUTH_REQUIRED")

if compose and "KELLNR_SETUP__ADMIN_PWD" in compose:
    errors.append("compose.yml contains KELLNR_SETUP__ADMIN_PWD")

if compose and "KELLNR_SETUP__ADMIN_TOKEN" in compose:
    errors.append("compose.yml contains KELLNR_SETUP__ADMIN_TOKEN")

for needle in (
    "dest: /etc/lab/kellnr/compose.yml",
    "docker-compose",
    "/etc/lab/kellnr/compose.yml",
    "/etc/lab/kellnr.env",
    'mode: "0600"',
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

if tasks and "apt:" in tasks:
    errors.append("tasks/main.yml contains apt:")

if tasks and "name: docker-compose" in tasks:
    errors.append("tasks/main.yml contains name: docker-compose")

for needle in (
    "delegate_to: localhost",
    "become: false",
    "lab-smoke",
    "1.0.0",
    "cargo publish",
    "--registry kellnr",
    "CARGO_REGISTRIES_KELLNR_TOKEN",
    "CARGO_HTTP_CAINFO",
    "no_log: true",
    "ensure-access.py",
    "LAB_CI_USER",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

for needle in (
    "/api/v1/auth/login",
    "/api/v1/users",
    "/api/v1/groups",
    "/api/v1/users/me/tokens",
    "kellnr-group.done",
    "KELLNR_CI_TOKEN",
):
    if access and needle not in access:
        errors.append(f"ensure-access.py missing {needle!r}")

if access and ("crate_users" in access or "crate_groups" in access):
    errors.append("ensure-access.py assigns crate owners")

for needle in (
    "cargo.lab.local {",
    "tls /etc/lab/tls/cert.pem /etc/lab/tls/key.pem",
    "reverse_proxy kellnr:8000",
    "git.lab.local {",
    "reverse_proxy gitea:3000",
    "npm.lab.local {",
    "reverse_proxy verdaccio:4873",
):
    if caddyfile and needle not in caddyfile:
        errors.append(f"Caddyfile missing {needle!r}")

if play:
    tls_at = play.find("\n    - tls\n")
    gitea_at = play.find("\n    - gitea\n")
    caddy_at = play.find("\n    - caddy\n")
    verdaccio_at = play.find("\n    - verdaccio\n")
    kellnr_at = play.find("\n    - kellnr\n")
    if kellnr_at < 0:
        errors.append("infra.yml does not apply the kellnr role")
    if min(tls_at, gitea_at, caddy_at, verdaccio_at) < 0 or not (
        tls_at < gitea_at < caddy_at < verdaccio_at < kellnr_at
    ):
        errors.append(
            "infra.yml role order is not tls, gitea, caddy, verdaccio, kellnr"
        )

for needle in (
    "[registries.kellnr]",
    'index = "sparse+https://cargo.lab.local/api/v1/crates/"',
    'credential-provider = ["cargo:token"]',
    "[source.crates-io]",
    'replace-with = "kellnr-cratesio"',
    "[source.kellnr-cratesio]",
    'registry = "sparse+https://cargo.lab.local/api/v1/cratesio/"',
):
    if cargo and needle not in cargo:
        errors.append(f"config.toml missing {needle!r}")

if cargo and re.search(r"(?m)^\s*token\s*=", cargo):
    errors.append("config.toml contains a token = line")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("kellnr assets ok")
PY
