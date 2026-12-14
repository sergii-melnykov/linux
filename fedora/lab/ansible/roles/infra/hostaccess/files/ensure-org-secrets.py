#!/usr/bin/env python3
"""Create organization Actions secrets that are not already present."""

import json
import os
import pathlib
import subprocess
import sys
import urllib.error
import urllib.request

COMPOSE = "/etc/lab/gitea/compose.yml"
WANTED = ("REGISTRY_TOKEN", "NPM_TOKEN", "NPM_LAB_TOKEN", "CARGO_TOKEN", "DEPLOY_SSH_KEY")
DEPLOY_KEY = "/etc/lab/hostaccess/deploy"


def missing_secrets(existing, wanted):
    return [name for name in wanted if name not in existing]


def secret_names(listed):
    if isinstance(listed, list):
        items = listed
    else:
        items = listed.get("secrets", [])
    return {item["name"] for item in items}


def main():
    org = os.environ["LAB_GITEA_ORG"]
    admin = read_env(pathlib.Path("/etc/lab/gitea-admin.env"))
    ci = read_env(pathlib.Path("/etc/lab/gitea-ci.env"))
    verdaccio = read_env(pathlib.Path("/etc/lab/verdaccio-publish.env"))
    kellnr_ci = read_env(pathlib.Path("/etc/lab/kellnr-ci.env"))
    values = {
        "REGISTRY_TOKEN": ci["GITEA_CI_TOKEN"],
        "NPM_TOKEN": verdaccio["VERDACCIO_TOKEN_ci"],
        "NPM_LAB_TOKEN": verdaccio["VERDACCIO_TOKEN_ci"],
        "CARGO_TOKEN": kellnr_ci["KELLNR_CI_TOKEN"],
        "DEPLOY_SSH_KEY": pathlib.Path(DEPLOY_KEY).read_text(),
    }
    token = admin["GITEA_ADMIN_TOKEN"]
    listed = api("GET", f"/api/v1/orgs/{org}/actions/secrets", token)
    names = secret_names(listed)
    wanted = tuple(
        name.strip()
        for name in os.environ.get("LAB_ORG_SECRETS", ",".join(WANTED)).split(",")
        if name.strip()
    )
    changed = False
    for name in missing_secrets(names, wanted):
        api(
            "PUT",
            f"/api/v1/orgs/{org}/actions/secrets/{name}",
            token,
            {"data": values[name]},
        )
        changed = True
    print("changed" if changed else "unchanged")


def read_env(path):
    values = {}
    for line in path.read_text().splitlines():
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key] = value
    return values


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


def api(method, path, token, body=None):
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
        sys.stderr.write(f"{method} {path} failed: {exc.code} {detail}\n")
        sys.exit(1)
    if not raw:
        return {}
    return json.loads(raw)


if __name__ == "__main__":
    main()
