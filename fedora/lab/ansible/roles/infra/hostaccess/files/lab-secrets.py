#!/usr/bin/env python3
"""Gitea organization and repository state for CI: visibility, repositories, branch
protection, Actions secrets, runners.

Input: JSON in LAB_SECRETS_SPEC.

    {
      "org": "lab",
      "org_visibility": "private",              # public, limited, or private
      "create_repos": ["app", ...],             # created empty and private when missing
      "protect_branches": {"repo": ["main", ...], ...},  # no force push, no deletion
      "org_secrets": {"NAME": SOURCE, ...},
      "remove_org_secrets": ["NAME", ...],
      "repo_secrets": {"repo": {"NAME": SOURCE, ...}, ...},
      "remove_runners": ["runner name", ...]    # organization runners
    }

A SOURCE is {"value": "..."}, {"file": "/path"}, or {"env": ["/path/file.env", "KEY"]}.

Fingerprint rule (spec/registries-auth.md): Gitea never returns a secret, so this
script keeps a SHA-256 of each secret's source in FINGERPRINTS. A secret is written
when it is missing in Gitea or its fingerprint differs, and at no other time.

Prints "changed" or "unchanged".
"""

import hashlib
import json
import os
import pathlib
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

COMPOSE = "/etc/lab/gitea/compose.yml"
ADMIN_ENV = pathlib.Path("/etc/lab/gitea-admin.env")
FINGERPRINTS = pathlib.Path("/etc/lab/hostaccess/fingerprints")


def main():
    spec = json.loads(os.environ["LAB_SECRETS_SPEC"])
    org = spec["org"]
    token = read_env(ADMIN_ENV)["GITEA_ADMIN_TOKEN"]
    gitea = Gitea(token)
    prints = read_fingerprints()
    changed = False

    if "org_visibility" in spec:
        changed |= ensure_visibility(gitea, org, spec["org_visibility"])

    for repo in spec.get("create_repos", []):
        changed |= ensure_repo(gitea, org, repo)

    for repo, branches in spec.get("protect_branches", {}).items():
        for branch in branches:
            changed |= ensure_protection(gitea, org, repo, branch)

    base = f"/api/v1/orgs/{org}/actions/secrets"
    changed |= apply_secrets(gitea, base, f"org/{org}", spec.get("org_secrets", {}), prints)
    present = secret_names(gitea.call("GET", base))
    for name in spec.get("remove_org_secrets", []):
        if name in present:
            gitea.call("DELETE", f"{base}/{name}")
            changed = True
        prints.pop(f"org/{org}/{name}", None)

    for repo, secrets in spec.get("repo_secrets", {}).items():
        base = f"/api/v1/repos/{org}/{repo}/actions/secrets"
        changed |= apply_secrets(gitea, base, f"repo/{org}/{repo}", secrets, prints)

    for name in spec.get("remove_runners", []):
        changed |= remove_runner(gitea, org, name)

    write_fingerprints(prints)
    print("changed" if changed else "unchanged")


def apply_secrets(gitea, base, key_prefix, secrets, prints):
    if not secrets:
        return False
    present = secret_names(gitea.call("GET", base))
    changed = False
    for name, source in secrets.items():
        value = resolve(source)
        digest = hashlib.sha256(value.encode()).hexdigest()
        key = f"{key_prefix}/{name}"
        if name in present and prints.get(key) == digest:
            continue
        gitea.call("PUT", f"{base}/{name}", {"data": value})
        prints[key] = digest
        # Keep the record current after each write, so a later failure in this run
        # does not make the next run write the same secret again.
        write_fingerprints(prints)
        changed = True
    return changed


def ensure_repo(gitea, org, repo):
    if gitea.call("GET", f"/api/v1/repos/{org}/{repo}", missing_ok=True) is not None:
        return False
    gitea.call(
        "POST",
        f"/api/v1/orgs/{org}/repos",
        {"name": repo, "private": True, "auto_init": False},
    )
    return True


def ensure_visibility(gitea, org, visibility):
    current = gitea.call("GET", f"/api/v1/orgs/{org}")
    if current.get("visibility") == visibility:
        return False
    gitea.call("PATCH", f"/api/v1/orgs/{org}", {"visibility": visibility})
    return True


# Pushes stay open to everyone with write access; a protected branch cannot be
# deleted, and force push is off. The rule may name a branch that does not exist yet.
PROTECTION = {"enable_push": True, "enable_force_push": False}


def ensure_protection(gitea, org, repo, branch):
    base = f"/api/v1/repos/{org}/{repo}/branch_protections"
    current = gitea.call("GET", f"{base}/{urllib.parse.quote(branch, safe='')}", missing_ok=True)
    if current is None:
        gitea.call("POST", base, {"rule_name": branch, **PROTECTION})
        return True
    if all(current.get(key) == value for key, value in PROTECTION.items()):
        return False
    gitea.call("PATCH", f"{base}/{urllib.parse.quote(branch, safe='')}", PROTECTION)
    return True


def remove_runner(gitea, org, name):
    listed = gitea.call("GET", f"/api/v1/orgs/{org}/actions/runners")
    runners = listed.get("runners", []) if isinstance(listed, dict) else listed
    changed = False
    for runner in runners:
        if runner.get("name") == name:
            gitea.call("DELETE", f"/api/v1/orgs/{org}/actions/runners/{runner['id']}")
            changed = True
    return changed


def resolve(source):
    if "value" in source:
        return source["value"]
    if "file" in source:
        return pathlib.Path(source["file"]).read_text()
    path, key = source["env"]
    return read_env(pathlib.Path(path))[key]


def secret_names(listed):
    items = listed if isinstance(listed, list) else listed.get("secrets", [])
    return {item["name"] for item in items}


def read_fingerprints():
    if not FINGERPRINTS.exists():
        return {}
    return json.loads(FINGERPRINTS.read_text())


def write_fingerprints(prints):
    text = json.dumps(prints, indent=2, sort_keys=True) + "\n"
    if FINGERPRINTS.exists() and FINGERPRINTS.read_text() == text:
        return
    FINGERPRINTS.parent.mkdir(mode=0o755, exist_ok=True)
    tmp = FINGERPRINTS.with_suffix(".tmp")
    tmp.write_text(text)
    tmp.chmod(0o600)
    tmp.replace(FINGERPRINTS)


def read_env(path):
    values = {}
    for line in path.read_text().splitlines():
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key] = value
    return values


class Gitea:
    def __init__(self, token):
        self.token = token
        self.base = f"http://{container_ip()}:3000"

    def call(self, method, path, body=None, missing_ok=False):
        if method == "GET":
            sep = "&" if "?" in path else "?"
            path = f"{path}{sep}{urllib.parse.urlencode({'limit': 50})}"
        data = None if body is None else json.dumps(body).encode()
        request = urllib.request.Request(
            self.base + path,
            data=data,
            method=method,
            headers={
                "authorization": "token " + self.token,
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


if __name__ == "__main__":
    main()
