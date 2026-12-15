#!/usr/bin/env python3
"""Write the login user's lab client files.

Every lab entry is set to the value of the current guest: a missing entry is added,
and an entry left by an earlier infra-vm is replaced. Lines that do not belong to
the lab stay as they are. Prints "changed" or "unchanged", never a secret.
"""

import base64
import json
import os
import pathlib
import urllib.parse

NPM_REGISTRY = "https://npm.lab.local"
NPM_TOKEN_KEY = "//npm.lab.local/:_authToken"
CARGO_HEADER = "[registries.kellnr]"
GIT_HOST = "git.lab.local"
GIT_SECTION = '[credential "https://git.lab.local"]'


def main():
    admin = os.environ["LAB_ADMIN_USER"]
    gitea = parse_env(os.environ["LAB_GITEA_ADMIN_ENV"])
    verdaccio = parse_env(os.environ["LAB_VERDACCIO_ENV"])
    kellnr = parse_env(os.environ["LAB_KELLNR_ENV"])
    zot = parse_env(os.environ["LAB_ZOT_ENV"])
    home = pathlib.Path(os.environ["HOME"])
    scope = os.environ.get("LAB_NPM_SCOPE", "@me1a")
    gitea_user = gitea["GITEA_ADMIN_USER"]
    gitea_token = gitea["GITEA_ADMIN_TOKEN"]
    git_credentials = home / ".config" / "lab" / "git-credentials"
    changed = False
    changed |= ensure_assignments(
        home / ".npmrc",
        {
            "registry": NPM_REGISTRY,
            f"{scope}:registry": NPM_REGISTRY,
            "//npm.lab.local/:cafile": os.environ["LAB_CA"],
            NPM_TOKEN_KEY: verdaccio[f"VERDACCIO_TOKEN_{admin}"],
        },
    )
    changed |= ensure_cargo_token(
        home / ".cargo" / "credentials.toml",
        kellnr["KELLNR_SETUP__ADMIN_TOKEN"],
    )
    for config in (
        home / ".docker" / "config.json",
        home / ".config" / "helm" / "registry" / "config.json",
    ):
        changed |= ensure_registry_auth(config, GIT_HOST, gitea_user, gitea_token)
    changed |= ensure_git_credentials(git_credentials, gitea_user, gitea_token)
    changed |= ensure_gitconfig(home / ".gitconfig", git_credentials)
    changed |= ensure_assignments(
        home / ".config" / "lab" / "credentials",
        {
            "gitea_user": gitea_user,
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


def assignment_key(line):
    body = line.strip()
    if not body or body[0] in "#;" or "=" not in body:
        return None
    return body.split("=", 1)[0].strip()


def ensure_assignments(path, wanted):
    """Set key=value lines: one line per wanted key, other lines untouched."""
    seen = set()
    out = []
    for line in read_lines(path):
        key = assignment_key(line)
        if key not in wanted:
            out.append(line)
        elif key not in seen:
            seen.add(key)
            out.append(f"{key}={wanted[key]}")
    out += [f"{key}={value}" for key, value in wanted.items() if key not in seen]
    return write_lines(path, out)


def ensure_cargo_token(path, token):
    wanted = "token = " + json.dumps(token)
    section = ""
    found = False
    out = []
    for line in read_lines(path):
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            section = stripped
        if section == CARGO_HEADER and stripped.startswith("token"):
            if not found:
                out.append(wanted)
            found = True
            continue
        out.append(line)
    if not found and CARGO_HEADER in out:
        out.insert(out.index(CARGO_HEADER) + 1, wanted)
    elif not found:
        if out and out[-1].strip():
            out.append("")
        out += [CARGO_HEADER, wanted]
    return write_lines(path, out)


def ensure_registry_auth(path, host, user, token):
    data = json.loads(path.read_text()) if path.exists() else {}
    auths = dict(data.get("auths") or {})
    entry = dict(auths.get(host) or {})
    raw = base64.b64encode(f"{user}:{token}".encode()).decode()
    if entry.get("auth") == raw:
        path.chmod(0o600)
        return False
    entry["auth"] = raw
    auths[host] = entry
    data["auths"] = auths
    return write_if_changed(path, json.dumps(data, indent=2) + "\n", 0o600)


def ensure_git_credentials(path, user, token):
    quoted_user = urllib.parse.quote(user, safe="")
    quoted_token = urllib.parse.quote(token, safe="")
    wanted = f"https://{quoted_user}:{quoted_token}@{GIT_HOST}"
    lines = read_lines(path)
    out = [wanted if GIT_HOST in line else line for line in lines]
    if wanted not in out:
        out.append(wanted)
    return write_lines(path, out)


def ensure_gitconfig(path, credentials_path):
    previous = path.read_text() if path.exists() else ""
    if GIT_SECTION in previous:
        return False
    text = previous
    if text and not text.endswith("\n"):
        text += "\n"
    text += GIT_SECTION + "\n\thelper = store --file " + str(credentials_path) + "\n"
    return write_if_changed(path, text, 0o644)


def read_lines(path):
    return path.read_text().splitlines() if path.exists() else []


def write_lines(path, lines):
    """Write a secret file. An unchanged list of lines leaves the file's bytes alone."""
    if path.exists() and lines == read_lines(path):
        path.chmod(0o600)
        return False
    return write_if_changed(path, "\n".join(lines).rstrip("\n") + "\n", 0o600)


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
