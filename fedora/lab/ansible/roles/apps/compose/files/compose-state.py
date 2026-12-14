#!/usr/bin/env python3
"""Report which Compose projects can start: their APP_TAG images exist in Gitea Packages.

Input: argv[1] is JSON {"<project>": {"images": [...]}}. Registry user and token come
from LAB_REG_ENV, the text of /etc/lab/gitea-pull.env on infra-vm. Output: JSON {"<project>": {"deployed": bool,
"tag": str, "missing": [...]}}. Read-only: HEAD on manifests, no pull.
"""

import base64
import json
import os
import pathlib
import re
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request

REGISTRY = "git.lab.local"
OWNER = "lab"
CA = "/etc/lab/tls/rootCA.pem"
ACCEPT = ", ".join(
    [
        "application/vnd.oci.image.index.v1+json",
        "application/vnd.oci.image.manifest.v1+json",
        "application/vnd.docker.distribution.manifest.list.v2+json",
        "application/vnd.docker.distribution.manifest.v2+json",
    ]
)


def read_env(text):
    return dict(line.split("=", 1) for line in text.splitlines() if "=" in line)


def app_tag(project):
    path = pathlib.Path(f"/etc/lab/{project}.env")
    if not path.is_file():
        return ""
    return read_env(path.read_text()).get("APP_TAG", "").strip()


def bearer(ctx, challenge, repo, user, token):
    params = dict(re.findall(r'(\w+)="([^"]*)"', challenge))
    realm = params.pop("realm")
    query = {"scope": f"repository:{repo}:pull"}
    if "service" in params:
        query["service"] = params["service"]
    req = urllib.request.Request(realm + "?" + urllib.parse.urlencode(query))
    basic = base64.b64encode(f"{user}:{token}".encode()).decode()
    req.add_header("Authorization", f"Basic {basic}")
    with urllib.request.urlopen(req, context=ctx, timeout=15) as resp:
        body = json.load(resp)
    return body.get("token") or body["access_token"]


def manifest_exists(ctx, image, tag, user, token):
    repo = f"{OWNER}/{image}"
    url = f"https://{REGISTRY}/v2/{repo}/manifests/{tag}"
    auth = None
    for _ in range(2):
        req = urllib.request.Request(url, method="HEAD")
        req.add_header("Accept", ACCEPT)
        if auth:
            req.add_header("Authorization", f"Bearer {auth}")
        try:
            with urllib.request.urlopen(req, context=ctx, timeout=15):
                return True
        except urllib.error.HTTPError as exc:
            if exc.code == 404:
                return False
            challenge = exc.headers.get("WWW-Authenticate", "")
            if exc.code == 401 and auth is None and challenge.lower().startswith("bearer"):
                auth = bearer(ctx, challenge[len("bearer"):].strip(), repo, user, token)
                continue
            raise
    return False


def main():
    projects = json.loads(sys.argv[1])
    login = read_env(os.environ["LAB_REG_ENV"])
    user = login["GITEA_PULL_USER"]
    token = login["GITEA_PULL_TOKEN"]
    ctx = ssl.create_default_context(cafile=CA)
    result = {}
    for project, spec in projects.items():
        tag = app_tag(project)
        if not tag or tag in ("pending", "latest"):
            result[project] = {"deployed": False, "tag": tag, "missing": spec["images"]}
            continue
        missing = [i for i in spec["images"] if not manifest_exists(ctx, i, tag, user, token)]
        result[project] = {"deployed": not missing, "tag": tag, "missing": missing}
    json.dump(result, sys.stdout)
    print()


if __name__ == "__main__":
    main()
