#!/usr/bin/env python3
"""Point existing lab client tokens at the current guest. Do not print secrets."""

import base64
import json
import os
import pathlib
import urllib.parse

NPM_TOKEN_KEY = "//npm.lab.local/:_authToken"
CARGO_HEADER = "[registries.kellnr]"


def main():
    admin = os.environ["LAB_ADMIN_USER"]
    gitea = parse_env(os.environ["LAB_GITEA_ADMIN_ENV"])
    verdaccio = parse_env(os.environ["LAB_VERDACCIO_ENV"])
    kellnr = parse_env(os.environ["LAB_KELLNR_ENV"])
    home = pathlib.Path(os.environ["HOME"])
    changed = False
    changed |= sync_assignment(
        home / ".npmrc",
        NPM_TOKEN_KEY,
        verdaccio[f"VERDACCIO_TOKEN_{admin}"],
    )
    changed |= sync_cargo_token(
        home / ".cargo" / "credentials.toml",
        kellnr["KELLNR_SETUP__ADMIN_TOKEN"],
    )
    changed |= sync_registry_auth(
        home / ".docker" / "config.json",
        "git.lab.local",
        gitea["GITEA_ADMIN_USER"],
        gitea["GITEA_ADMIN_TOKEN"],
    )
    changed |= sync_registry_auth(
        home / ".config" / "helm" / "registry" / "config.json",
        "git.lab.local",
        gitea["GITEA_ADMIN_USER"],
        gitea["GITEA_ADMIN_TOKEN"],
    )
    changed |= sync_git_credentials(
        home / ".config" / "lab" / "git-credentials",
        gitea["GITEA_ADMIN_USER"],
        gitea["GITEA_ADMIN_TOKEN"],
    )
    changed |= sync_passwords(
        home / ".config" / "lab" / "credentials",
        {
            "gitea_user": gitea["GITEA_ADMIN_USER"],
            "gitea_password": gitea["GITEA_ADMIN_PASSWORD"],
            "verdaccio_user": admin,
            "verdaccio_password": verdaccio[f"VERDACCIO_PASSWORD_{admin}"],
            "kellnr_user": admin,
            "kellnr_password": kellnr["KELLNR_SETUP__ADMIN_PWD"],
        },
    )
    print("changed" if changed else "unchanged")


def parse_env(text):
    values = {}
    for line in text.splitlines():
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key] = value
    return values


def write_if_changed(path, text):
    previous = path.read_text() if path.exists() else None
    if previous == text:
        path.chmod(0o600)
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(0o600)
    return True


def sync_assignment(path, key, value):
    if not path.exists():
        return False
    prefix = key + "="
    changed = False
    out = []
    for line in path.read_text().splitlines():
        if line.startswith(prefix):
            new = prefix + value
            changed = changed or line != new
            out.append(new)
        else:
            out.append(line)
    if not changed:
        return False
    return write_if_changed(path, "\n".join(out) + "\n")


def sync_cargo_token(path, token):
    if not path.exists():
        return False
    wanted = "token = " + json.dumps(token)
    section = ""
    changed = False
    out = []
    for line in path.read_text().splitlines():
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            section = stripped
        if section == CARGO_HEADER and stripped.startswith("token"):
            changed = changed or line != wanted
            out.append(wanted)
            continue
        out.append(line)
    if not changed:
        return False
    return write_if_changed(path, "\n".join(out) + "\n")


def sync_registry_auth(path, host, user, token):
    if not path.exists():
        return False
    data = json.loads(path.read_text())
    auths = dict(data.get("auths") or {})
    if host not in auths:
        return False
    raw = base64.b64encode(f"{user}:{token}".encode()).decode()
    if auths[host].get("auth") == raw:
        return False
    auths[host]["auth"] = raw
    data["auths"] = auths
    return write_if_changed(path, json.dumps(data, indent=2) + "\n")


def sync_git_credentials(path, user, token):
    if not path.exists():
        return False
    quoted_user = urllib.parse.quote(user, safe="")
    quoted_token = urllib.parse.quote(token, safe="")
    wanted = f"https://{quoted_user}:{quoted_token}@git.lab.local"
    changed = False
    out = []
    for line in path.read_text().splitlines():
        if "git.lab.local" in line:
            changed = changed or line != wanted
            out.append(wanted)
        else:
            out.append(line)
    if not changed:
        return False
    return write_if_changed(path, "\n".join(out) + "\n")


def sync_passwords(path, wanted):
    if not path.exists():
        return False
    changed = False
    out = []
    for line in path.read_text().splitlines():
        if "=" not in line:
            out.append(line)
            continue
        key, _value = line.split("=", 1)
        if key in wanted and line != f"{key}={wanted[key]}":
            changed = True
            out.append(f"{key}={wanted[key]}")
        else:
            out.append(line)
    if not changed:
        return False
    return write_if_changed(path, "\n".join(out) + "\n")


if __name__ == "__main__":
    main()
