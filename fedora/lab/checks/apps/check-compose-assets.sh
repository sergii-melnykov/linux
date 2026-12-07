#!/usr/bin/env bash
set -euo pipefail

LAB_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${LAB_DIR}" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
projects = root.parents[2]
errors = []

def text(path):
    file = path if isinstance(path, pathlib.Path) else root / path
    if not file.is_file():
        errors.append(f"{path} missing")
        return ""
    return file.read_text()

def secret_assignment(label, body):
    if body and re.search(r"(?i)(passwd|password|secret_key)\s*[:=]", body):
        errors.append(f"{label} contains a secret assignment")
    if body and "BEGIN OPENSSH PRIVATE KEY" in body:
        errors.append(f"{label} contains a private key")
    if body and re.search(r"(?i):latest\b", body):
        errors.append(f"{label} uses a floating latest tag")

play = text("ansible/playbooks/apps/main.yml")
tasks = text("ansible/roles/apps/compose/tasks/main.yml")
nadom = text("ansible/roles/apps/compose/files/nadom-compose.yml")
notebook = text("ansible/roles/apps/compose/files/notebook-compose.yml")
ingress = text("ansible/roles/apps/compose/files/ingress.yaml")
nadom_workflow = text(projects / "master-nadom" / ".gitea" / "workflows" / "deploy.yml")
notebook_workflow = text(projects / "notebook" / ".gitea" / "workflows" / "deploy.yml")

if play:
    order = ("tls", "k3s", "compose", "backup", "tunnel")
    positions = [play.find(f"\n    - {name}\n") for name in order]
    if min(positions) < 0 or positions != sorted(positions):
        errors.append("apps.yml role order is not tls, k3s, compose, backup, tunnel")

for needle in (
    "name: docker-compose",
    "name: deploy",
    "groups: docker",
    ".local/share/lab/deploy.pub",
    "authorized_key",
    "path: /etc/lab/nadom",
    "path: /etc/lab/notebook",
    "path: /etc/lab/nadom.env",
    "path: /etc/lab/notebook.env",
    "not nadom_env.stat.exists",
    "not notebook_env.stat.exists",
    "secrets.token_hex",
    "no_log: true",
    'mode: "0660"',
    "dest: /etc/lab/nadom/compose.yml",
    "dest: /etc/lab/notebook/compose.yml",
    "docker/db-init/",
    "notebook/deploy/backup.env",
    "dest: /etc/lab/notebook-backup.env",
    "192.168.130.10 git.lab.local zot.lab.local",
    "/etc/docker/certs.d/git.lab.local/ca.crt",
    "/etc/docker/certs.d/zot.lab.local/ca.crt",
    "dest: /etc/docker/daemon.json",
    "remote_src: true",
    "create",
    "namespace",
    "- compose",
    "create secret tls lab-tls",
    "--cert=/etc/lab/tls/cert.pem",
    "--key=/etc/lab/tls/key.pem",
    "dest: /etc/lab/compose-ingress.yaml",
    "kubectl",
    "apply",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

if tasks and "docker-compose up" in tasks:
    errors.append("tasks/main.yml starts compose")

daemon = text("ansible/roles/apps/compose/files/daemon.json")
if daemon and '"registry-mirrors": ["https://zot.lab.local"]' not in daemon:
    errors.append("daemon.json does not mirror Docker Hub through Zot")

for label, body, needles in (
    (
        "nadom-compose.yml",
        nadom,
        (
            "git.lab.local/lab/nadom-nginx:${APP_TAG}",
            "git.lab.local/lab/nadom-php:${APP_TAG}",
            "192.168.130.20:9002:80",
            "127.0.0.1:9002:80",
            "/etc/lab/nadom.env",
            "nadom-image:/var/www/html/image",
            "nadom-storage:/var/www/html/system/storage",
            "nadom-export:/var/www/html/export",
            "docker.io/library/mariadb:10.6",
            "/etc/lab/nadom/db-init:/docker-entrypoint-initdb.d:ro",
        ),
    ),
    (
        "notebook-compose.yml",
        notebook,
        (
            "git.lab.local/lab/notebook-next:${APP_TAG}",
            "git.lab.local/lab/notebook-api:${APP_TAG}",
            "192.168.130.20:9001:9000",
            "127.0.0.1:9001:9000",
            "/etc/lab/notebook.env",
            "/etc/lab/notebook-backup.env",
            "/etc/lab/notebook/nginx.conf:/etc/nginx/nginx.conf:ro",
            "docker.io/library/postgres:16",
            "zot.lab.local/solectrus/postgres-s3-backup:16",
        ),
    ),
):
    for needle in needles:
        if body and needle not in body:
            errors.append(f"{label} missing {needle!r}")
    allowed_loopback = {
        "nadom-compose.yml": "127.0.0.1:9002:80",
        "notebook-compose.yml": "127.0.0.1:9001:9000",
    }
    if body and "0.0.0.0" in body:
        errors.append(f"{label} publishes on every interface")
    if body and "127.0.0.1" in body.replace(allowed_loopback[label], ""):
        errors.append(f"{label} publishes an unexpected localhost port")
    if body and "phpmyadmin" in body:
        errors.append(f"{label} includes phpMyAdmin")
    secret_assignment(label, body)

for needle in (
    "ingressClassName: traefik",
    "secretName: lab-tls",
    "nadom.lab.local",
    "notebook.lab.local",
    "ip: 192.168.130.20",
    "port: 9002",
    "port: 9001",
):
    if ingress and needle not in ingress:
        errors.append(f"ingress.yaml missing {needle!r}")

if ingress and "tls.crt" in ingress:
    errors.append("ingress.yaml embeds a certificate")

for label, body, images in (
    (
        "master-nadom workflow",
        nadom_workflow,
        (
            "git.lab.local/lab/nadom-php:${APP_TAG}",
            "git.lab.local/lab/nadom-nginx:${APP_TAG}",
            "docker/php/Dockerfile.lab",
            "docker/nginx/Dockerfile.lab",
            "ENV_FILE=/etc/lab/nadom.env",
            "COMPOSE_FILE=/etc/lab/nadom/compose.yml",
        ),
    ),
    (
        "notebook workflow",
        notebook_workflow,
        (
            "git.lab.local/lab/notebook-next:${APP_TAG}",
            "git.lab.local/lab/notebook-api:${APP_TAG}",
            "next/Dockerfile.pub",
            "api/Dockerfile.pub",
            "ENV_FILE=/etc/lab/notebook.env",
            "COMPOSE_FILE=/etc/lab/notebook/compose.yml",
        ),
    ),
):
    for needle in (
        "workflow_dispatch:",
        "default: false",
        "inputs.deploy == 'true'",
        "github.sha",
        "deploy@192.168.130.20",
        "StrictHostKeyChecking=accept-new",
        "docker login git.lab.local --username lab",
        "docker-compose --env-file",
        "secrets.REGISTRY_TOKEN",
        "secrets.DEPLOY_SSH_KEY",
        "APP_TAG=",
    ) + images:
        if body and needle not in body:
            errors.append(f"{label} missing {needle!r}")
    if body and "secrets.REGISTRY_USER" in body:
        errors.append(f"{label} treats the registry user as a secret")

if notebook_workflow and "npm.lab.local" not in notebook_workflow:
    errors.append("notebook workflow missing 'npm.lab.local'")
    if body and re.search(r"(?m)^on:\s*\[push\]\s*$", body):
        errors.append(f"{label} triggers on every push")
    if body and re.search(r"(?m)^\s*branches:\s*$", body):
        errors.append(f"{label} triggers on a branch push")
    secret_assignment(label, body)

for repo in ("master-nadom", "notebook"):
    github = projects / repo / ".github" / "workflows" / "deploy.yml"
    if github.is_file():
        errors.append(f"{repo} has .github/workflows/deploy.yml")

spec = text("SPEC.md")
for needle in (
    "nadom.lab.local",
    "notebook.lab.local",
    "192.168.130.20",
    "git.lab.local/lab/",
    "APP_TAG",
    ".gitea/workflows/deploy.yml",
    "DEPLOY_SSH_KEY",
    "workflow_dispatch",
    "### Compose apps",
):
    if spec and needle not in spec:
        errors.append(f"SPEC.md missing {needle!r}")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("compose assets ok")
PY
