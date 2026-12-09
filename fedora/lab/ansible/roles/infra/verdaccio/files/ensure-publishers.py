#!/usr/bin/env python3
"""Add listed Verdaccio publishers. Leave every other htpasswd line in place."""

import base64
import http.client
import json
import os
import pathlib
import secrets
import socket
import ssl
import subprocess
import sys
import urllib.error
import urllib.request

ENV_PATH = pathlib.Path("/etc/lab/verdaccio-publish.env")
COMPOSE = "/etc/lab/verdaccio/compose.yml"
HTPASSWD = "/verdaccio/storage/htpasswd"


def merge_htpasswd(text, users):
    """Return htpasswd text with users appended when missing.

    users maps a username to the password hash. Existing lines stay, including
    users that are not in the map.
    """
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

    users = [name for name in os.environ["LAB_VERDACCIO_USERS"].split(",") if name]
    env = read_env(ENV_PATH)
    current = read_htpasswd()
    present = set()
    for line in current.splitlines():
        if ":" in line:
            present.add(line.split(":", 1)[0])
    pending = {}
    changed = False
    for user in users:
        password_key = f"VERDACCIO_PASSWORD_{user}"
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
            write_htpasswd(merged)
            changed = True
    for user in users:
        token_key = f"VERDACCIO_TOKEN_{user}"
        if token_key in env and env[token_key]:
            continue
        env[token_key] = npm_token(user, env[f"VERDACCIO_PASSWORD_{user}"])
        changed = True
    keys = []
    for user in users:
        keys.append(f"VERDACCIO_PASSWORD_{user}")
        keys.append(f"VERDACCIO_TOKEN_{user}")
    changed |= write_env(ENV_PATH, keys, env)
    print("changed" if changed else "unchanged")


def npm_token(user, password):
    body = json.dumps(
        {"name": user, "password": password, "email": f"{user}@lab.local"}
    ).encode()
    basic = base64.b64encode(f"{user}:{password}".encode()).decode()
    request = urllib.request.Request(
        f"https://npm.lab.local/-/user/org.couchdb.user:{user}",
        data=body,
        headers={
            "content-type": "application/json",
            "accept": "application/json",
            "authorization": "Basic " + basic,
        },
        method="PUT",
    )
    try:
        with opener().open(request, timeout=30) as response:
            payload = json.load(response)
    except urllib.error.HTTPError as exc:
        sys.stderr.write(exc.read().decode(errors="replace"))
        sys.exit(exc.code)
    token = payload.get("token")
    if not token:
        sys.exit("verdaccio login returned no token")
    return token


class SNIConnection(http.client.HTTPSConnection):
    def connect(self):
        raw = socket.create_connection(("127.0.0.1", self.port or 443), self.timeout)
        self.sock = self._context.wrap_socket(raw, server_hostname=self.host)


def opener():
    context = ssl.create_default_context(cafile="/etc/lab/tls/rootCA.pem")

    class Handler(urllib.request.HTTPSHandler):
        def https_open(self, req):
            return self.do_open(SNIConnection, req, context=context)

    return urllib.request.build_opener(Handler)


def read_htpasswd():
    script = f"cat {HTPASSWD} 2>/dev/null || true"
    result = subprocess.run(
        ["docker-compose", "-f", COMPOSE, "exec", "-T", "verdaccio", "sh", "-c", script],
        text=True,
        capture_output=True,
    )
    if result.returncode != 0:
        sys.stderr.write(result.stderr)
        sys.exit(result.returncode)
    return result.stdout


def write_htpasswd(text):
    script = f"""
f={HTPASSWD}
mkdir -p "$(dirname "$f")"
if [ -f "$f" ]; then
  owner=$(stat -c '%u:%g' "$f")
else
  owner=10001:65533
fi
cat > "$f"
chown "$owner" "$f"
"""
    result = subprocess.run(
        [
            "docker-compose",
            "-f",
            COMPOSE,
            "exec",
            "-T",
            "-u",
            "root",
            "verdaccio",
            "sh",
            "-c",
            script,
        ],
        input=text,
        text=True,
        capture_output=True,
    )
    if result.returncode != 0:
        sys.stderr.write(result.stderr)
        sys.exit(result.returncode)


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
