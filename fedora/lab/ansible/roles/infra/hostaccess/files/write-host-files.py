#!/usr/bin/env python3
"""Write the login user's lab client files. Do not replace a token that is already there."""

import base64
import json
import os
import pathlib
import re
import sys
import urllib.parse

NPM_REGISTRY = "https://npm.lab.local"
TOKEN_KEY = "//npm.lab.local/:_authToken"
CARGO_HEADER = "[registries.kellnr]"
GIT_SECTION = '[credential "https://git.lab.local"]'
TOKEN_LINE = re.compile(r"(?m)^\s*token\s*=")


def main():
    admin = os.environ["LAB_ADMIN_USER"]
    gitea = parse_env(os.environ["LAB_GITEA_ADMIN_ENV"])
    verdaccio = parse_env(os.environ["LAB_VERDACCIO_ENV"])
    kellnr = parse_env(os.environ["LAB_KELLNR_ENV"])
    zot = parse_env(os.environ["LAB_ZOT_ENV"])
    home = pathlib.Path(os.environ["HOME"])
    ca = os.environ["LAB_CA"]
    changed = False
    changed |= ensure_npm(
        home / ".npmrc",
        ca,
        verdaccio[f"VERDACCIO_TOKEN_{admin}"],
        os.environ.get("LAB_NPM_SCOPE", "@me1a"),
    )
    changed |= ensure_cargo_credentials(
        home / ".cargo" / "credentials.toml",
        kellnr["KELLNR_SETUP__ADMIN_TOKEN"],
    )
    changed |= ensure_registry_auth(
        home / ".docker" / "config.json",
        "git.lab.local",
        gitea["GITEA_ADMIN_USER"],
        gitea["GITEA_ADMIN_TOKEN"],
    )
    changed |= ensure_registry_auth(
        home / ".config" / "helm" / "registry" / "config.json",
        "git.lab.local",
        gitea["GITEA_ADMIN_USER"],
        gitea["GITEA_ADMIN_TOKEN"],
    )
    git_credentials = home / ".config" / "lab" / "git-credentials"
    changed |= ensure_git_credentials(
        git_credentials,
        gitea["GITEA_ADMIN_USER"],
        gitea["GITEA_ADMIN_TOKEN"],
    )
    changed |= ensure_gitconfig(home / ".gitconfig", git_credentials)
    changed |= ensure_passwords(
        home / ".config" / "lab" / "credentials",
        {
            "gitea_user": gitea["GITEA_ADMIN_USER"],
            "gitea_password": gitea["GITEA_ADMIN_PASSWORD"],
            "verdaccio_user": admin,
            "verdaccio_password": verdaccio[f"VERDACCIO_PASSWORD_{admin}"],
            "kellnr_user": admin,
            "kellnr_password": kellnr["KELLNR_SETUP__ADMIN_PWD"],
            "zot_user": zot[f"ZOT_USER_{admin}"],
            "zot_password": zot[f"ZOT_PASSWORD_{admin}"],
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


def assignment(line):
    body = line.strip()
    if not body or body[0] in "#;" or "=" not in body:
        return None
    key, value = body.split("=", 1)
    return key.strip(), value.strip()


def ensure_npm(path, ca, token, scope):
    wanted = {
        "registry": NPM_REGISTRY,
        f"{scope}:registry": NPM_REGISTRY,
        "//npm.lab.local/:cafile": ca,
    }
    previous = path.read_text() if path.exists() else ""
    seen = set()
    out = []
    token_seen = False
    for line in previous.splitlines():
        parsed = assignment(line)
        if parsed is None:
            out.append(line)
            continue
        key, _value = parsed
        if key == TOKEN_KEY:
            if token_seen:
                continue
            token_seen = True
            out.append(line)
            continue
        if key in wanted:
            if key in seen:
                continue
            seen.add(key)
            out.append(f"{key}={wanted[key]}")
            continue
        out.append(line)
    for key, value in wanted.items():
        if key not in seen:
            out.append(f"{key}={value}")
    if not token_seen:
        out.append(f"{TOKEN_KEY}={token}")
    text = "\n".join(out).rstrip("\n") + "\n"
    return write_if_changed(path, text, 0o600)


def ensure_cargo_credentials(path, token):
    previous = path.read_text() if path.exists() else ""
    if TOKEN_LINE.search(previous):
        write_secret_mode(path)
        return False
    line = "token = " + json.dumps(token)
    if CARGO_HEADER in previous:
        text = previous.replace(CARGO_HEADER, CARGO_HEADER + "\n" + line, 1)
        if not text.endswith("\n"):
            text += "\n"
    else:
        block = CARGO_HEADER + "\n" + line + "\n"
        text = previous
        if text and not text.endswith("\n"):
            text += "\n"
        if text and not text.endswith("\n\n"):
            text += "\n"
        text += block
    return write_if_changed(path, text, 0o600)


def ensure_registry_auth(path, host, user, token):
    previous = {}
    if path.exists():
        previous = json.loads(path.read_text())
    data = dict(previous)
    auths = dict(data.get("auths") or {})
    if host in auths:
        write_secret_mode(path)
        return False
    raw = base64.b64encode(f"{user}:{token}".encode()).decode()
    auths[host] = {"auth": raw}
    data["auths"] = auths
    text = json.dumps(data, indent=2) + "\n"
    return write_if_changed(path, text, 0o600)


def ensure_git_credentials(path, user, token):
    previous = path.read_text() if path.exists() else ""
    if "git.lab.local" in previous:
        write_secret_mode(path)
        return False
    quoted_user = urllib.parse.quote(user, safe="")
    quoted_token = urllib.parse.quote(token, safe="")
    line = f"https://{quoted_user}:{quoted_token}@git.lab.local"
    text = previous
    if text and not text.endswith("\n"):
        text += "\n"
    text += line + "\n"
    return write_if_changed(path, text, 0o600)


def ensure_gitconfig(path, credentials_path):
    previous = path.read_text() if path.exists() else ""
    if GIT_SECTION in previous:
        return False
    helper = "\thelper = store --file " + str(credentials_path)
    block = GIT_SECTION + "\n" + helper + "\n"
    text = previous
    if text and not text.endswith("\n"):
        text += "\n"
    text += block
    return write_if_changed(path, text, 0o644)


def ensure_passwords(path, wanted):
    previous = path.read_text() if path.exists() else ""
    present = set()
    out = []
    for line in previous.splitlines():
        parsed = assignment(line)
        if parsed is not None:
            present.add(parsed[0])
        out.append(line)
    changed = False
    for key, value in wanted.items():
        if key in present:
            continue
        out.append(f"{key}={value}")
        changed = True
    if not changed and path.exists():
        write_secret_mode(path)
        return False
    text = "\n".join(out).rstrip("\n") + "\n"
    return write_if_changed(path, text, 0o600)


def write_secret_mode(path):
    if path.exists():
        path.chmod(0o600)


def write_if_changed(path, text, mode):
    previous = path.read_text() if path.exists() else None
    if previous == text:
        path.chmod(mode)
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(mode)
    return True


if __name__ == "__main__":
    main()
