#!/usr/bin/env bash
set -euo pipefail

LAB_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${LAB_DIR}" <<'PY'
import importlib.util
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile

root = pathlib.Path(sys.argv[1])
errors = []

def text(path):
    file = root / path
    if not file.is_file():
        errors.append(f"missing {path}")
        return ""
    return file.read_text()

for play in (
    "ansible/playbooks/host/up.yml",
    "ansible/playbooks/host/mkcert.yml",
):
    body = text(play)
    if "\n    - clients\n" not in body and "\n  - clients\n" not in body:
        errors.append(f"{play} does not apply the clients role")

tasks = text("ansible/roles/host/clients/tasks/main.yml")
for needle in (
    "apply-client-config.py",
    "merge-docker-mirror.py",
    "/etc/docker/certs.d/zot.lab.local/ca.crt",
    "/etc/docker/certs.d/git.lab.local/ca.crt",
    "notify: Restart Docker",
    'changed_when: lab_clients.stdout == "changed"',
    'changed_when: docker_mirror.stdout == "changed"',
):
    if needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

handler = text("ansible/roles/host/clients/handlers/main.yml")
if "name: docker" not in handler or "state: restarted" not in handler:
    errors.append("handlers/main.yml does not restart docker")

apply = text("ansible/roles/host/clients/files/apply-client-config.py")
for needle in (
    "https://npm.lab.local",
    "@me1a:registry",
    "//npm.lab.local/:cafile",
    "sparse+https://cargo.lab.local/api/v1/crates/",
    "sparse+https://cargo.lab.local/api/v1/cratesio/",
    'replace-with = "kellnr-cratesio"',
    'credential-provider = ["cargo:token"]',
    "cainfo",
):
    if needle not in apply:
        errors.append(f"apply-client-config.py missing {needle!r}")
if "token =" in apply:
    errors.append("apply-client-config.py contains a token = line")

mirror = text("ansible/roles/host/clients/files/merge-docker-mirror.py")
for needle in (
    "https://zot.lab.local",
    "registry-mirrors",
):
    if needle not in mirror:
        errors.append(f"merge-docker-mirror.py missing {needle!r}")
if "insecure-registries" in mirror:
    errors.append("merge-docker-mirror.py mentions insecure-registries")

def run(script, args, env):
    result = subprocess.run(
        [sys.executable, str(root / script), *args],
        env=env,
        text=True,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        errors.append(f"{script} failed: {result.stderr.strip() or result.stdout.strip()}")
    return result.stdout.strip()

if not errors:
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = pathlib.Path(tmp)
        ca = tmp_path / "rootCA.pem"
        ca.write_text("-----BEGIN CERTIFICATE-----\nlab\n-----END CERTIFICATE-----\n")
        home = tmp_path / "home"
        home.mkdir()
        npmrc = home / ".npmrc"
        npmrc.write_text("allow-scripts=@stripe/cli\ncafile=" + str(ca) + "\n")
        cargo = home / ".cargo" / "config.toml"
        cargo.parent.mkdir()
        cargo.write_text("[build]\njobs = 1\n\n[http]\ntimeout = 30\n")
        env = os.environ.copy()
        env["HOME"] = str(home)
        script = "ansible/roles/host/clients/files/apply-client-config.py"
        first = run(script, [str(ca)], env)
        second = run(script, [str(ca)], env)
        if first != "changed":
            errors.append(f"apply-client-config.py first run printed {first!r}")
        if second != "unchanged":
            errors.append(f"apply-client-config.py second run printed {second!r}")
        npm_text = npmrc.read_text()
        for needle in (
            "allow-scripts=@stripe/cli",
            "registry=https://npm.lab.local",
            "@me1a:registry=https://npm.lab.local",
            "//npm.lab.local/:cafile=" + str(ca),
        ):
            if needle not in npm_text:
                errors.append(f".npmrc missing {needle!r}")
        if "\ncafile=" in "\n" + npm_text:
            errors.append(".npmrc kept a bare cafile for the lab CA")
        cargo_text = cargo.read_text()
        for needle in (
            "[build]\njobs = 1",
            "timeout = 30",
            'cainfo = "' + str(ca) + '"',
            'index = "sparse+https://cargo.lab.local/api/v1/crates/"',
            'registry = "sparse+https://cargo.lab.local/api/v1/cratesio/"',
            'replace-with = "kellnr-cratesio"',
        ):
            if needle not in cargo_text:
                errors.append(f"cargo config missing {needle!r}")
        daemon = tmp_path / "daemon.json"
        daemon.write_text(json.dumps({"insecure-registries": ["localhost:5000"]}))
        mirror_script = "ansible/roles/host/clients/files/merge-docker-mirror.py"
        mirror_first = run(mirror_script, [str(daemon)], os.environ.copy())
        mirror_second = run(mirror_script, [str(daemon)], os.environ.copy())
        if mirror_first != "changed":
            errors.append(f"merge-docker-mirror.py first run printed {mirror_first!r}")
        if mirror_second != "unchanged":
            errors.append(f"merge-docker-mirror.py second run printed {mirror_second!r}")
        data = json.loads(daemon.read_text())
        if data.get("insecure-registries") != ["localhost:5000"]:
            errors.append(f"daemon.json dropped insecure-registries: {data}")
        if data.get("registry-mirrors") != ["https://zot.lab.local"]:
            errors.append(f"daemon.json mirrors {data.get('registry-mirrors')}")

        host_env = os.environ.copy()
        host_env["HOME"] = str(home)
        host_env["LAB_ADMIN_USER"] = "admin"
        host_env["LAB_CA"] = str(ca)
        host_env["LAB_GITEA_ADMIN_ENV"] = (
            "GITEA_ADMIN_USER=admin\n"
            "GITEA_ADMIN_PASSWORD=gitea-pass\n"
            "GITEA_ADMIN_TOKEN=gitea-token\n"
        )
        host_env["LAB_VERDACCIO_ENV"] = (
            "VERDACCIO_PASSWORD_admin=npm-pass\n"
            "VERDACCIO_TOKEN_admin=npm-token\n"
            "VERDACCIO_TOKEN_ci=ci-secret\n"
        )
        host_env["LAB_KELLNR_ENV"] = (
            "KELLNR_SETUP__ADMIN_PWD=cargo-pass\n"
            "KELLNR_SETUP__ADMIN_TOKEN=cargo-token\n"
        )
        host_env["LAB_ZOT_ENV"] = (
            "ZOT_USER_admin=admin\n"
            "ZOT_PASSWORD_admin=zot-pass\n"
        )
        host_env["KELLNR_CI_TOKEN"] = "ci-secret"
        host_script = "ansible/roles/infra/hostaccess/files/write-host-files.py"
        host_first = run(host_script, [], host_env)
        host_second = run(host_script, [], host_env)
        if host_first != "changed":
            errors.append(f"write-host-files.py first run printed {host_first!r}")
        if host_second != "unchanged":
            errors.append(f"write-host-files.py second run printed {host_second!r}")
        npm_text = npmrc.read_text()
        if "//npm.lab.local/:_authToken=npm-token" not in npm_text:
            errors.append(".npmrc missing the admin token")
        if "ci-secret" in npm_text:
            errors.append(".npmrc contains the ci token")
        kept = run(script, [str(ca)], env)
        npm_text = npmrc.read_text()
        if "//npm.lab.local/:_authToken=npm-token" not in npm_text:
            errors.append("apply-client-config.py removed the npm token")
        if "allow-scripts=@stripe/cli" not in npm_text:
            errors.append("apply-client-config.py removed allow-scripts")
        if npmrc.stat().st_mode & 0o777 != 0o600:
            errors.append(f".npmrc mode is {oct(npmrc.stat().st_mode & 0o777)}")
        if kept not in {"changed", "unchanged"}:
            errors.append(f"apply-client-config.py after token printed {kept!r}")
        cargo_text = cargo.read_text()
        if re.search(r"(?m)^\s*token\s*=", cargo_text):
            errors.append("cargo config.toml contains a token")
        credentials = (home / ".cargo" / "credentials.toml").read_text()
        if 'token = "cargo-token"' not in credentials:
            errors.append("cargo credentials.toml missing the admin token")
        if "ci-secret" in credentials:
            errors.append("cargo credentials.toml contains the ci token")
        docker_config = json.loads((home / ".docker" / "config.json").read_text())
        if "git.lab.local" not in docker_config.get("auths", {}):
            errors.append("docker config missing git.lab.local")
        helm_config = json.loads(
            (home / ".config" / "helm" / "registry" / "config.json").read_text()
        )
        if "git.lab.local" not in helm_config.get("auths", {}):
            errors.append("helm registry config missing git.lab.local")
        gitconfig = (home / ".gitconfig").read_text()
        if '[credential "https://git.lab.local"]' not in gitconfig:
            errors.append("gitconfig missing the lab credential section")
        git_credentials = (home / ".config" / "lab" / "git-credentials").read_text()
        if "git.lab.local" not in git_credentials or "ci-secret" in git_credentials:
            errors.append("git credentials are missing or contain the ci token")
        password_file = home / ".config" / "lab" / "credentials"
        password_text = password_file.read_text()
        for needle in (
            "gitea_password=gitea-pass",
            "verdaccio_password=npm-pass",
            "kellnr_password=cargo-pass",
            "zot_password=zot-pass",
        ):
            if needle not in password_text:
                errors.append(f"credentials file missing {needle}")
        if "ci-secret" in password_text or "VERDACCIO_TOKEN_ci" in password_text:
            errors.append("credentials file contains a ci secret")
        if password_file.stat().st_mode & 0o777 != 0o600:
            errors.append("credentials file is not mode 0600")
        seeded = tmp_path / "seed-home"
        seeded.mkdir()
        seeded_npm = seeded / ".npmrc"
        seeded_npm.write_text("//npm.lab.local/:_authToken=keep-me\n")
        seed_env = host_env.copy()
        seed_env["HOME"] = str(seeded)
        seed_env["LAB_VERDACCIO_ENV"] = host_env["LAB_VERDACCIO_ENV"].replace(
            "npm-token", "replacement-token"
        )
        seed_run = run(host_script, [], seed_env)
        if "keep-me" not in seeded_npm.read_text():
            errors.append("write-host-files.py replaced an existing npm token")
        if "replacement-token" in seeded_npm.read_text():
            errors.append("write-host-files.py wrote over an existing npm token")
        if seed_run not in {"changed", "unchanged"}:
            errors.append(f"write-host-files.py seed run printed {seed_run!r}")

        secrets_path = root / "ansible/roles/infra/hostaccess/files/ensure-org-secrets.py"
        secrets_spec = importlib.util.spec_from_file_location("ensure_org_secrets", secrets_path)
        secrets_module = importlib.util.module_from_spec(secrets_spec)
        secrets_spec.loader.exec_module(secrets_module)
        present = {"REGISTRY_TOKEN"}
        wanted = ("REGISTRY_TOKEN", "NPM_TOKEN", "CARGO_TOKEN")
        if secrets_module.missing_secrets(present, wanted) != ["NPM_TOKEN", "CARGO_TOKEN"]:
            errors.append("missing_secrets would rewrite an existing organization secret")
        if secrets_module.secret_names([]) != set():
            errors.append("secret_names rejected an empty list")
        if secrets_module.secret_names([{"name": "REGISTRY_TOKEN"}]) != {"REGISTRY_TOKEN"}:
            errors.append("secret_names ignored a list response")
        if secrets_module.secret_names({"secrets": [{"name": "NPM_TOKEN"}]}) != {"NPM_TOKEN"}:
            errors.append("secret_names ignored an object response")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("client assets ok")
PY
