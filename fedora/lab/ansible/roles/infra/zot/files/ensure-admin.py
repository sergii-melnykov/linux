#!/usr/bin/env python3
"""Add listed Zot users to htpasswd. Leave every other line in place."""

import os
import pathlib
import secrets
import sys

HTPASSWD = pathlib.Path("/etc/lab/zot/htpasswd")
ENV_PATH = pathlib.Path("/etc/lab/zot-admin.env")


def merge_htpasswd(text, users):
    lines = [line for line in text.splitlines() if line != ""]
    present = set()
    for line in lines:
        if ":" in line:
            present.add(line.split(":", 1)[0])
    added = []
    for user, hashed in users.items():
        if user in present:
            continue
        lines.append(f"{user}:{hashed}")
        added.append(user)
    body = ("\n".join(lines) + "\n") if lines else ""
    return body, added


def main():
    import crypt

    users = [name for name in os.environ["LAB_ZOT_USERS"].split(",") if name]
    env = read_env(ENV_PATH)
    current = HTPASSWD.read_text() if HTPASSWD.exists() else ""
    present = set()
    for line in current.splitlines():
        if ":" in line:
            present.add(line.split(":", 1)[0])
    pending = {}
    changed = False
    for user in users:
        password_key = f"ZOT_PASSWORD_{user}"
        if user in present:
            if password_key not in env:
                sys.exit(f"user {user} is in htpasswd but {password_key} is not saved")
            continue
        if password_key not in env:
            env[password_key] = secrets.token_hex(24)
        hashed = crypt.crypt(env[password_key], crypt.mksalt(crypt.METHOD_BLOWFISH))
        if not str(hashed).startswith("$2"):
            sys.exit("bcrypt unavailable")
        pending[user] = hashed
    if pending:
        merged, added = merge_htpasswd(current, pending)
        if added:
            HTPASSWD.write_text(merged)
            HTPASSWD.chmod(0o644)
            changed = True
    keys = []
    for user in users:
        keys.append(f"ZOT_USER_{user}")
        keys.append(f"ZOT_PASSWORD_{user}")
        env[f"ZOT_USER_{user}"] = user
    changed |= write_env(ENV_PATH, keys, env)
    print("changed" if changed else "unchanged")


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
    path.write_text(text)
    path.chmod(0o600)
    return True


if __name__ == "__main__":
    main()
