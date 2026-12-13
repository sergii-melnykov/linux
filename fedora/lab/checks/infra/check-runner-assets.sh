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

compose = text("ansible/roles/infra/runner/files/compose.yml")
config = text("ansible/roles/infra/runner/files/config.yaml")
tasks = text("ansible/roles/infra/runner/tasks/main.yml")
play = text("ansible/playbooks/infra/main.yml")
gitea_compose = text("ansible/roles/infra/gitea/files/compose.yml")

for needle in (
    "image: gitea/runner:6.1.0-dind",
    "restart: always",
    "privileged: true",
    "GITEA_INSTANCE_URL: https://git.lab.local/",
    "GITEA_RUNNER_NAME: infra-vm",
    "CONFIG_FILE: /etc/gitea-runner/config.yaml",
    "ubuntu-latest:docker://docker.gitea.com/runner-images:ubuntu-latest",
    "ubuntu-26.04:docker://docker.gitea.com/runner-images:ubuntu-26.04",
    "ubuntu-24.04:docker://docker.gitea.com/runner-images:ubuntu-24.04",
    "ubuntu-22.04:docker://docker.gitea.com/runner-images:ubuntu-22.04",
    "git.lab.local:192.168.130.10",
    "zot.lab.local:192.168.130.10",
    "npm.lab.local:192.168.130.10",
    "/etc/lab/runner/config.yaml:/etc/gitea-runner/config.yaml:ro",
    "/etc/lab/runner/daemon.json:/etc/docker/daemon.json:ro",
    "/etc/lab/tls/rootCA.pem:/etc/gitea-runner/ca.crt:ro",
    "/etc/lab/tls/rootCA.pem:/etc/docker/certs.d/git.lab.local/ca.crt:ro",
    "/etc/lab/tls/rootCA.pem:/etc/docker/certs.d/zot.lab.local/ca.crt:ro",
    "/etc/lab/runner/ca-bundle.crt:/etc/lab/runner/ca-bundle.crt:ro",
    "runner:/data",
    "runner-docker:/var/lib/docker",
    "/etc/lab/runner.env",
    "external: true",
    "name: lab-infra",
):
    if compose and needle not in compose:
        errors.append(f"compose.yml missing {needle!r}")

if compose and re.search(r"(?m)^\s*ports\s*:", compose):
    errors.append("compose.yml publishes ports")

if compose and "docker.sock" in compose:
    errors.append("compose.yml mounts the host docker socket")

if config and "ca_file: /etc/gitea-runner/ca.crt" not in config:
    errors.append("config.yaml missing ca_file /etc/gitea-runner/ca.crt")

if config and "insecure:" in config:
    errors.append("config.yaml sets insecure")

if config and re.search(r"(?m)^\s*network\s*:", config):
    errors.append("config.yaml sets container.network")

for needle in (
    "path: /etc/lab/runner",
    "path: /etc/lab/runner.env",
    'mode: "0600"',
    "not runner_env.stat.exists",
    "generate-runner-token",
    '"--scope"',
    "LAB_GITEA_ORG",
    '"--user"',
    '"git"',
    "no_log: true",
    "retries:",
    "until:",
    "dest: /etc/lab/runner/compose.yml",
    "dest: /etc/lab/runner/config.yaml",
    "dest: /etc/lab/runner/daemon.json",
    "src: daemon.json",
    "cat /etc/ssl/certs/ca-certificates.crt /etc/lab/tls/rootCA.pem > /etc/lab/runner/ca-bundle.crt",
    "docker-compose",
    "/etc/lab/runner/compose.yml",
    "/etc/lab/gitea/compose.yml",
    "GITEA_RUNNER_REGISTRATION_TOKEN",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

if tasks and "apt:" in tasks:
    errors.append("tasks/main.yml contains apt:")

if tasks and "name: docker-compose" in tasks:
    errors.append("tasks/main.yml contains name: docker-compose")

if gitea_compose and "GITEA_RUNNER_REGISTRATION_TOKEN" in gitea_compose:
    errors.append("gitea compose.yml sets GITEA_RUNNER_REGISTRATION_TOKEN")

for needle in (
    "no_log: true",
    "dest: /etc/lab/runner/kubeconfig",
    'mode: "0644"',
    "client-key-data",
    "--force-recreate",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

# CI gets the lab-ci ServiceAccount kubeconfig from the apps play, never k3s admin.
for needle in ("k3s.yaml", "delegate_to: apps-vm"):
    if tasks and needle in tasks:
        errors.append(f"tasks/main.yml contains {needle!r}")

if tasks:
    kube_at = tasks.find("dest: /etc/lab/runner/kubeconfig")
    start_at = tasks.find("name: Start Act Runner")
    if kube_at < 0 or start_at < 0 or kube_at > start_at:
        errors.append("tasks/main.yml writes kubeconfig after the runner starts")

if tasks and "src: kubeconfig" in tasks:
    errors.append("tasks/main.yml copies a kubeconfig from the role files")

if (root / "ansible/roles/infra/runner/files/kubeconfig").is_file():
    errors.append("runner kubeconfig is in git")

for needle in (
    "/etc/lab/runner/kubeconfig:/etc/gitea-runner/kubeconfig:ro",
):
    if compose and needle not in compose:
        errors.append(f"compose.yml missing {needle!r}")

if config and "/etc/gitea-runner/kubeconfig:/home/runner/.kube/config:ro" not in config:
    errors.append("config.yaml missing the kubeconfig volume")

if config and "/etc/lab/runner/ca-bundle.crt:/etc/ssl/certs/ca-certificates.crt:ro" not in config:
    errors.append("config.yaml missing the job CA bundle volume")

if config and "--add-host=git.lab.local:192.168.130.10" not in config:
    errors.append("config.yaml missing git.lab.local add-host")

if config and "--add-host=zot.lab.local:192.168.130.10" not in config:
    errors.append("config.yaml missing zot.lab.local add-host")

if config and "--add-host=npm.lab.local:192.168.130.10" not in config:
    errors.append("config.yaml missing npm.lab.local add-host")

daemon = text("ansible/roles/infra/runner/files/daemon.json")
if daemon and '"registry-mirrors": ["https://zot.lab.local"]' not in daemon:
    errors.append("daemon.json does not mirror Docker Hub through Zot")

if tasks:
    daemon_at = tasks.find("dest: /etc/lab/runner/daemon.json")
    start_at = tasks.find("name: Start Act Runner")
    if daemon_at < 0 or start_at < 0 or daemon_at > start_at:
        errors.append("tasks/main.yml writes daemon.json after the runner starts")

if play:
    order = (
        "tls",
        "gitea",
        "caddy",
        "verdaccio",
        "kellnr",
        "zot",
        "runner",
    )
    positions = [play.find(f"\n    - {name}\n") for name in order]
    if positions[-1] < 0:
        errors.append("infra.yml does not apply the runner role")
    if min(positions) < 0 or positions != sorted(positions):
        errors.append(
            "infra.yml role order is not tls, gitea, caddy, verdaccio, kellnr, zot, runner"
        )
    hostaccess_at = play.find("\n    - hostaccess\n")
    backup_at = play.find("\n    - backup\n")
    if hostaccess_at < 0 or hostaccess_at < positions[-1]:
        errors.append("infra.yml does not apply hostaccess after the runner")
    if backup_at >= 0 and hostaccess_at > backup_at:
        errors.append("infra.yml applies hostaccess after backup")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("runner assets ok")
PY
