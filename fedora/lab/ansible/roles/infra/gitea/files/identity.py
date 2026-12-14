#!/usr/bin/env python3
"""Create the Gitea admin, the ci and pull users, organization lab, and its teams once.

The ci token is rotated once (marker CI_ROTATED): the token issued before phase 21
was stored as a pull secret in app namespaces.
"""

import base64
import json
import os
import pathlib
import secrets
import subprocess
import sys
import urllib.error
import urllib.request

ADMIN_ENV = pathlib.Path("/etc/lab/gitea-admin.env")
CI_ENV = pathlib.Path("/etc/lab/gitea-ci.env")
PULL_ENV = pathlib.Path("/etc/lab/gitea-pull.env")
CI_ROTATED = pathlib.Path("/etc/lab/gitea-ci-token-rotated")
CI_TOKEN_OLD = "lab-ci"
CI_TOKEN_NEW = "lab-ci-2"
COMPOSE = "/etc/lab/gitea/compose.yml"
ADMIN_SCOPES = "write:repository,write:package,write:organization"
CI_SCOPES = "write:package"
PULL_SCOPES = "read:package"


def main():
    org = os.environ["LAB_GITEA_ORG"]
    admin = os.environ["LAB_ADMIN_USER"]
    ci = os.environ["LAB_CI_USER"]
    pull = os.environ["LAB_PULL_USER"]
    changed = False
    listed = gitea("admin", "user", "list")
    if listed.returncode != 0:
        sys.stderr.write(listed.stderr)
        sys.exit(listed.returncode)
    names = usernames(listed.stdout)
    if org in names:
        sys.exit(f"user {org} already exists; not deleting it")
    admin_env = read_env(ADMIN_ENV)
    ci_env = read_env(CI_ENV)
    pull_env = read_env(PULL_ENV)
    admin_env["GITEA_ADMIN_USER"] = admin
    ci_env["GITEA_CI_USER"] = ci
    pull_env["GITEA_PULL_USER"] = pull
    # Every password and token is written to disk as soon as it exists, so a
    # failed run never leaves a Gitea user whose secret is lost.
    admin_save = saver(ADMIN_ENV, ("GITEA_ADMIN_USER", "GITEA_ADMIN_PASSWORD", "GITEA_ADMIN_TOKEN"), admin_env)
    ci_save = saver(CI_ENV, ("GITEA_CI_USER", "GITEA_CI_PASSWORD", "GITEA_CI_TOKEN"), ci_env)
    pull_save = saver(PULL_ENV, ("GITEA_PULL_USER", "GITEA_PULL_PASSWORD", "GITEA_PULL_TOKEN"), pull_env)
    changed |= ensure_user(names, admin, admin_env, "GITEA_ADMIN_PASSWORD", True, admin_save)
    changed |= ensure_user(names, ci, ci_env, "GITEA_CI_PASSWORD", False, ci_save)
    changed |= ensure_user(names, pull, pull_env, "GITEA_PULL_PASSWORD", False, pull_save)
    changed |= ensure_token(admin_env, "GITEA_ADMIN_TOKEN", admin, "lab-admin", ADMIN_SCOPES, admin_save)
    changed |= ensure_ci_token(ci_env, ci, ci_save)
    changed |= ensure_token(pull_env, "GITEA_PULL_TOKEN", pull, "lab-pull", PULL_SCOPES, pull_save)
    changed |= admin_save() | ci_save() | pull_save()
    if not CI_ROTATED.exists():
        CI_ROTATED.write_text("REGISTRY_TOKEN rotated once; do not rotate again.\n")
        CI_ROTATED.chmod(0o600)
        changed = True
    token = admin_env["GITEA_ADMIN_TOKEN"]
    changed |= ensure_org(org, token)
    changed |= ensure_team(org, "ci", ci, token, "Publish packages", "write")
    changed |= ensure_team(org, "pull", pull, token, "Read packages", "read")
    print("changed" if changed else "unchanged")


def usernames(text):
    found = []
    for line in text.splitlines():
        columns = line.split()
        if len(columns) < 2:
            continue
        if columns[0] == "ID" or columns[1] in {"Username", "Name"}:
            continue
        found.append(columns[1])
    return found


def ensure_user(names, username, env, password_key, is_admin, save):
    generated = password_key not in env
    if generated:
        env[password_key] = secrets.token_hex(24)
        save()
    if username in names:
        if not generated:
            return False
        # The user exists but its password was lost: set the saved one.
        set_password(username, env[password_key])
        return True
    argv = [
        "admin",
        "user",
        "create",
        "--username",
        username,
        "--password",
        env[password_key],
        "--email",
        f"{username}@lab.local",
        "--must-change-password=false",
    ]
    if is_admin:
        argv.append("--admin")
    created = gitea(*argv)
    if created.returncode != 0 and "already exists" not in (created.stderr + created.stdout):
        sys.stderr.write(created.stderr)
        sys.exit(created.returncode)
    return True


def set_password(username, password):
    changed = gitea(
        "admin",
        "user",
        "change-password",
        "--username",
        username,
        "--password",
        password,
        "--must-change-password=false",
    )
    if changed.returncode != 0:
        sys.stderr.write(changed.stderr or changed.stdout)
        sys.exit(changed.returncode or 1)


def ensure_token(env, key, username, token_name, scopes, save):
    if key in env and env[key]:
        return False
    issued = gitea(
        "admin",
        "user",
        "generate-access-token",
        "--username",
        username,
        "--token-name",
        token_name,
        "--scopes",
        scopes,
        "--raw",
    )
    if issued.returncode != 0 or not issued.stdout.strip():
        sys.stderr.write(issued.stderr or issued.stdout)
        sys.exit(issued.returncode or 1)
    env[key] = issued.stdout.strip()
    save()
    return True


def ensure_ci_token(env, username, save):
    """Issue the ci token, or rotate the pre-phase-21 token once."""
    if env.get("GITEA_CI_TOKEN") and CI_ROTATED.exists():
        return False
    password = env["GITEA_CI_PASSWORD"]
    # The token API takes basic auth only; make Gitea match the saved password
    # and clear must-change-password, which blocks basic auth.
    set_password(username, password)
    names = {item["name"] for item in api_basic("GET", f"/api/v1/users/{username}/tokens", username, password)}
    # A half-finished earlier rotation left lab-ci-2 without its value on disk.
    if CI_TOKEN_NEW in names:
        api_basic("DELETE", f"/api/v1/users/{username}/tokens/{CI_TOKEN_NEW}", username, password)
    env.pop("GITEA_CI_TOKEN", None)
    ensure_token(env, "GITEA_CI_TOKEN", username, CI_TOKEN_NEW, CI_SCOPES, save)
    if CI_TOKEN_OLD in names:
        api_basic("DELETE", f"/api/v1/users/{username}/tokens/{CI_TOKEN_OLD}", username, password)
    return True


def ensure_org(org, token):
    current = api("GET", f"/api/v1/orgs/{org}", token, missing_ok=True)
    if current is not None:
        return False
    api("POST", "/api/v1/orgs", token, {"username": org})
    return True


def ensure_team(org, name, member, token, description, packages):
    teams = api("GET", f"/api/v1/orgs/{org}/teams", token)
    for team in teams:
        if team.get("name") == name:
            return False
    created = api(
        "POST",
        f"/api/v1/orgs/{org}/teams",
        token,
        {
            "name": name,
            "description": description,
            "includes_all_repositories": False,
            "can_create_org_repo": False,
            "permission": "read",
            "units_map": {"repo.packages": packages},
        },
    )
    api("PUT", f"/api/v1/teams/{created['id']}/members/{member}", token)
    return True


def gitea(*args):
    return subprocess.run(
        [
            "docker-compose",
            "-f",
            COMPOSE,
            "exec",
            "-T",
            "--user",
            "git",
            "gitea",
            "gitea",
            *args,
        ],
        text=True,
        capture_output=True,
    )


def container_ip():
    listed = subprocess.run(
        ["docker-compose", "-f", COMPOSE, "ps", "-q", "gitea"],
        text=True,
        capture_output=True,
    )
    cid = listed.stdout.strip()
    if listed.returncode != 0 or not cid:
        sys.stderr.write(listed.stderr)
        sys.exit(listed.returncode or 1)
    inspected = subprocess.run(
        [
            "docker",
            "inspect",
            "-f",
            "{{range .NetworkSettings.Networks}}{{.IPAddress}}\n{{end}}",
            cid,
        ],
        text=True,
        capture_output=True,
    )
    if inspected.returncode != 0:
        sys.stderr.write(inspected.stderr)
        sys.exit(inspected.returncode)
    ips = [line.strip() for line in inspected.stdout.splitlines() if line.strip()]
    if not ips:
        sys.exit("gitea container has no IP")
    return ips[0]


def api(method, path, token, body=None, missing_ok=False):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(
        f"http://{container_ip()}:3000{path}",
        data=data,
        method=method,
        headers={
            "authorization": "token " + token,
            "content-type": "application/json",
            "accept": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            raw = response.read()
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode(errors="replace")
        if exc.code == 404 and missing_ok:
            return None
        sys.stderr.write(f"{method} {path} failed: {exc.code} {detail}\n")
        sys.exit(1)
    if not raw:
        return {}
    return json.loads(raw)


def api_basic(method, path, username, password):
    basic = base64.b64encode(f"{username}:{password}".encode()).decode()
    request = urllib.request.Request(
        f"http://{container_ip()}:3000{path}",
        method=method,
        headers={"authorization": "Basic " + basic, "accept": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            raw = response.read()
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode(errors="replace")
        sys.stderr.write(f"{method} {path} failed: {exc.code} {detail}\n")
        sys.exit(1)
    return json.loads(raw) if raw else {}


def read_env(path):
    if not path.exists():
        return {}
    values = {}
    for line in path.read_text().splitlines():
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key] = value
    return values


def saver(path, keys, values):
    return lambda: write_env(path, keys, values)


def write_env(path, keys, values):
    text = "".join(f"{key}={values[key]}\n" for key in keys if key in values)
    previous = path.read_text() if path.exists() else None
    if previous == text:
        return False
    path.parent.mkdir(mode=0o755, exist_ok=True)
    path.write_text(text)
    path.chmod(0o600)
    return True


if __name__ == "__main__":
    main()
