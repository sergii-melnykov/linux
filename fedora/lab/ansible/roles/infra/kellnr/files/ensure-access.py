#!/usr/bin/env python3
"""Create the Kellnr ci user and the lab group once. Do not assign crate owners."""

import http.client
import http.cookiejar
import json
import os
import pathlib
import secrets
import socket
import ssl
import sys
import urllib.error
import urllib.request

ADMIN_ENV = pathlib.Path("/etc/lab/kellnr.env")
CI_ENV = pathlib.Path("/etc/lab/kellnr-ci.env")
GROUP_MARKER = pathlib.Path("/etc/lab/kellnr-group.done")
CI_TOKEN_NAME = "lab-ci"


def main():
    admin = os.environ["LAB_ADMIN_USER"]
    ci = os.environ["LAB_CI_USER"]
    org = os.environ["LAB_GITEA_ORG"]
    admin_env = read_env(ADMIN_ENV)
    password = admin_env["KELLNR_SETUP__ADMIN_PWD"]
    ci_env = read_env(CI_ENV)
    changed = False
    admin_jar = login(admin, password)
    users = names(request("GET", "/api/v1/users", jar=admin_jar))
    password_key = "KELLNR_CI_PASSWORD"
    if ci not in users:
        if password_key not in ci_env:
            ci_env[password_key] = secrets.token_hex(24)
        request(
            "POST",
            "/api/v1/users",
            {
                "name": ci,
                "pwd1": ci_env[password_key],
                "pwd2": ci_env[password_key],
                "is_admin": False,
                "is_read_only": False,
            },
            jar=admin_jar,
        )
        changed = True
    elif password_key not in ci_env:
        sys.exit(f"user {ci} exists but {password_key} is not saved")
    if not GROUP_MARKER.exists():
        groups = names(request("GET", "/api/v1/groups", jar=admin_jar))
        if org not in groups:
            request("POST", "/api/v1/groups", {"name": org}, jar=admin_jar)
        request("PUT", f"/api/v1/groups/{org}/members/{admin}", jar=admin_jar)
        request("PUT", f"/api/v1/groups/{org}/members/{ci}", jar=admin_jar)
        GROUP_MARKER.write_text("created\n")
        GROUP_MARKER.chmod(0o644)
        changed = True
    token_key = "KELLNR_CI_TOKEN"
    if token_key not in ci_env or not ci_env[token_key]:
        ci_jar = login(ci, ci_env[password_key])
        issued = request(
            "POST",
            "/api/v1/users/me/tokens",
            {"name": CI_TOKEN_NAME},
            jar=ci_jar,
        )
        ci_env[token_key] = issued["token"]
        changed = True
    ci_env["KELLNR_CI_USER"] = ci
    changed |= write_env(
        CI_ENV,
        ("KELLNR_CI_USER", "KELLNR_CI_PASSWORD", "KELLNR_CI_TOKEN"),
        ci_env,
    )
    print("changed" if changed else "unchanged")


class SNIConnection(http.client.HTTPSConnection):
    def connect(self):
        raw = socket.create_connection(("127.0.0.1", self.port or 443), self.timeout)
        self.sock = self._context.wrap_socket(raw, server_hostname=self.host)


def opener(jar):
    context = ssl.create_default_context(cafile="/etc/lab/tls/rootCA.pem")

    class Handler(urllib.request.HTTPSHandler):
        def https_open(self, req):
            return self.do_open(SNIConnection, req, context=context)

    return urllib.request.build_opener(Handler, urllib.request.HTTPCookieProcessor(jar))


def login(user, password):
    jar = http.cookiejar.CookieJar()
    request(
        "POST",
        "/api/v1/auth/login",
        {"user": user, "pwd": password},
        jar=jar,
    )
    return jar


def request(method, path, body=None, jar=None):
    data = None if body is None else json.dumps(body).encode()
    call = urllib.request.Request(
        "https://cargo.lab.local" + path,
        data=data,
        method=method,
        headers={"content-type": "application/json", "accept": "application/json"},
    )
    try:
        with opener(jar).open(call, timeout=30) as response:
            raw = response.read()
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode(errors="replace")
        sys.stderr.write(f"{method} {path} failed: {exc.code} {detail}\n")
        sys.exit(1)
    if not raw:
        return {}
    return json.loads(raw)


def names(items):
    if isinstance(items, dict):
        for key in ("users", "groups", "data"):
            if key in items:
                items = items[key]
                break
        else:
            sys.exit(f"unexpected list: {items!r}")
    found = set()
    for item in items:
        if isinstance(item, str):
            found.add(item)
        elif isinstance(item, dict) and "name" in item:
            found.add(item["name"])
        else:
            sys.exit(f"unexpected list item: {item!r}")
    return found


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
