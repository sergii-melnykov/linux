#!/usr/bin/env python3
"""Create the Gitea admin, the ci user, organization lab, and the ci team once."""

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
COMPOSE = "/etc/lab/gitea/compose.yml"
ADMIN_SCOPES = "write:repository,write:package,write:organization"
CI_SCOPES = "write:package"


def main():
    org = os.environ["LAB_GITEA_ORG"]
    admin = os.environ["LAB_ADMIN_USER"]
    ci = os.environ["LAB_CI_USER"]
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
    changed |= ensure_user(names, admin, admin_env, "GITEA_ADMIN_PASSWORD", True)
    changed |= ensure_user(names, ci, ci_env, "GITEA_CI_PASSWORD", False)
    changed |= ensure_token(
        admin_env,
        "GITEA_ADMIN_TOKEN",
        admin,
        "lab-admin",
        ADMIN_SCOPES,
    )
    changed |= ensure_token(ci_env, "GITEA_CI_TOKEN", ci, "lab-ci", CI_SCOPES)
    admin_env["GITEA_ADMIN_USER"] = admin
    ci_env["GITEA_CI_USER"] = ci
    changed |= write_env(
        ADMIN_ENV,
        ("GITEA_ADMIN_USER", "GITEA_ADMIN_PASSWORD", "GITEA_ADMIN_TOKEN"),
        admin_env,
    )
    changed |= write_env(
        CI_ENV,
        ("GITEA_CI_USER", "GITEA_CI_PASSWORD", "GITEA_CI_TOKEN"),
        ci_env,
    )
    changed |= ensure_org(org, admin_env["GITEA_ADMIN_TOKEN"])
    changed |= ensure_team(org, ci, admin_env["GITEA_ADMIN_TOKEN"])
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


def ensure_user(names, username, env, password_key, is_admin):
    if username in names:
        if password_key not in env:
            sys.exit(f"user {username} exists but {password_key} is not saved")
        return False
    if password_key not in env:
        env[password_key] = secrets.token_hex(24)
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
    ]
    if is_admin:
        argv.append("--admin")
    created = gitea(*argv)
    if created.returncode != 0 and "already exists" not in (created.stderr + created.stdout):
        sys.stderr.write(created.stderr)
        sys.exit(created.returncode)
    return True


def ensure_token(env, key, username, token_name, scopes):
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
    return True


def ensure_org(org, token):
    current = api("GET", f"/api/v1/orgs/{org}", token, missing_ok=True)
    if current is not None:
        return False
    api("POST", "/api/v1/orgs", token, {"username": org})
    return True


def ensure_team(org, ci, token):
    teams = api("GET", f"/api/v1/orgs/{org}/teams", token)
    for team in teams:
        if team.get("name") == "ci":
            return False
    created = api(
        "POST",
        f"/api/v1/orgs/{org}/teams",
        token,
        {
            "name": "ci",
            "description": "Publish packages",
            "includes_all_repositories": False,
            "can_create_org_repo": False,
            "permission": "read",
            "units_map": {"repo.packages": "write"},
        },
    )
    api("PUT", f"/api/v1/teams/{created['id']}/members/{ci}", token)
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


def write_env(path, keys, values):
    text = "".join(f"{key}={values[key]}\n" for key in keys)
    previous = path.read_text() if path.exists() else None
    if previous == text:
        return False
    path.parent.mkdir(mode=0o755, exist_ok=True)
    path.write_text(text)
    path.chmod(0o600)
    return True


if __name__ == "__main__":
    main()
