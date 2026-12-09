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

compose = text("ansible/roles/infra/gitea/files/compose.yml")
tasks = text("ansible/roles/infra/gitea/tasks/main.yml")
publish = text("ansible/roles/infra/gitea/tasks/publish.yml")
identity = text("ansible/roles/infra/gitea/files/identity.py")
caddy_tasks = text("ansible/roles/infra/caddy/tasks/main.yml")
play = text("ansible/playbooks/infra/main.yml")

for needle in (
    "image: docker.gitea.com/gitea:28.4.0",
    "image: docker.io/library/postgres:18",
    "GITEA__database__DB_TYPE: postgres",
    "GITEA__database__HOST: postgres:5432",
    "GITEA__packages__ENABLED: \"true\"",
    "GITEA__security__INSTALL_LOCK: \"true\"",
    "GITEA__service__DISABLE_REGISTRATION: \"true\"",
    "GITEA__server__ROOT_URL: https://git.lab.local/",
    "env_file:",
    "/etc/lab/gitea.env",
    "gitea:/data",
    "postgres:/var/lib/postgresql",
    "condition: service_healthy",
    "healthcheck:",
    'test: ["CMD-SHELL", "pg_isready -U gitea -d gitea"]',
    "interval: 10s",
    "timeout: 5s",
    "retries: 5",
    "name: lab-infra",
):
    if compose and needle not in compose:
        errors.append(f"compose.yml missing {needle!r}")

if compose and re.search(r"(?m)^\s*ports\s*:", compose):
    errors.append("compose.yml publishes ports")

if compose and re.search(r"(?i)(passwd|password|secret_key)\s*[:=]", compose):
    errors.append("compose.yml contains a secret assignment")

for needle in (
    "name: docker-compose",
    "path: /etc/lab/gitea.env",
    'mode: "0600"',
    "not gitea_env.stat.exists",
    "secrets.token_hex",
    "dest: /etc/lab/gitea/compose.yml",
    "docker-compose",
    "-f",
    "/etc/lab/gitea/compose.yml",
    "up",
    "-d",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

if play:
    tls_at = play.find("\n    - tls\n")
    gitea_at = play.find("\n    - gitea\n")
    if tls_at < 0:
        errors.append("infra.yml does not apply the tls role")
    if gitea_at < 0:
        errors.append("infra.yml does not apply the gitea role")
    if tls_at >= 0 and gitea_at >= 0 and tls_at > gitea_at:
        errors.append("infra.yml applies gitea before tls")

for needle in (
    "identity.py",
    "LAB_GITEA_ORG",
    "LAB_ADMIN_USER",
    "LAB_CI_USER",
    "no_log: true",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

for needle in (
    "--admin",
    "generate-access-token",
    "write:repository,write:package,write:organization",
    "write:package",
    "not deleting it",
    "/api/v1/orgs/",
    "repo.packages",
    '"name": "ci"',
):
    if identity and needle not in identity:
        errors.append(f"identity.py missing {needle!r}")

if identity and "crate_users" in identity:
    errors.append("identity.py assigns crate owners")

for needle in (
    "GITEA_ADMIN_USER",
    "GITEA_ADMIN_TOKEN",
    "/etc/lab/gitea-admin.env",
    "lab-smoke",
    "1.0.0",
    "git.lab.local/lab/lab-smoke:1.0.0",
    "docker login",
    "docker push",
    "DOCKER_CONFIG",
    "/etc/docker/certs.d/git.lab.local/ca.crt",
    "no_log: true",
    "delegate_to: localhost",
    "become: false",
    "helm registry login",
    "helm show chart",
    "oci://git.lab.local/lab/lab-smoke",
    "--version",
    "helm package",
    "helm push",
    "oci://git.lab.local/lab",
    "--ca-file",
    "HELM_REGISTRY_CONFIG",
):
    if publish and needle not in publish:
        errors.append(f"publish.yml missing {needle!r}")

for needle in ("helm cm-push", "/api/packages/"):
    if publish and needle in publish:
        errors.append(f"publish.yml contains {needle!r}")

if caddy_tasks and "tasks_from: publish.yml" not in caddy_tasks:
    errors.append("caddy tasks missing 'tasks_from: publish.yml'")

if (root / "ansible/roles/infra/gitea/files/gitea-publish.env").is_file():
    errors.append("gitea-publish.env is in git")

if (root / "ansible/roles/infra/gitea/files/gitea-admin.env").is_file():
    errors.append("gitea-admin.env is in git")

if publish and "generate-access-token" in publish:
    errors.append("publish.yml still issues the access token")

if publish and '"--username"' in publish and '"lab"' in publish:
    errors.append("publish.yml creates the lab user")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("gitea assets ok")
PY
