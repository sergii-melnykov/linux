#!/usr/bin/env python3
"""Load the saved app image archive and push any tag that is not in Gitea yet."""

import os
import pathlib
import subprocess
import sys

CACHE = pathlib.Path(os.environ["HOME"]) / ".local/share/lab/rebuild-secrets"
ARCHIVE = CACHE / "app-images.tar"


def app_tag(name):
    path = CACHE / name
    if not path.is_file():
        return ""
    for line in path.read_text().splitlines():
        if line.startswith("APP_TAG="):
            return line.split("=", 1)[1].strip()
    return ""


def main():
    if not ARCHIVE.is_file():
        sys.exit(f"missing {ARCHIVE}")
    images = []
    nadom = app_tag("nadom.env")
    notebook = app_tag("notebook.env")
    if nadom and nadom != "pending":
        images.extend(
            [
                f"git.lab.local/lab/nadom-nginx:{nadom}",
                f"git.lab.local/lab/nadom-php:{nadom}",
            ]
        )
    if notebook and notebook != "pending":
        images.extend(
            [
                f"git.lab.local/lab/notebook-next:{notebook}",
                f"git.lab.local/lab/notebook-api:{notebook}",
            ]
        )
    if not images:
        sys.exit("saved env files have no APP_TAG")
    missing = []
    for image in images:
        inspect = subprocess.run(
            ["docker", "manifest", "inspect", image],
            capture_output=True,
            text=True,
        )
        if inspect.returncode != 0:
            missing.append(image)
    if not missing:
        print("present")
        return
    load = subprocess.run(
        ["docker", "load", "-i", str(ARCHIVE)],
        capture_output=True,
        text=True,
    )
    if load.returncode != 0:
        sys.stderr.write(load.stderr)
        raise SystemExit(load.returncode)
    for image in missing:
        push = subprocess.run(
            ["docker", "push", image],
            capture_output=True,
            text=True,
        )
        if push.returncode != 0:
            sys.stderr.write(push.stderr)
            raise SystemExit(push.returncode)
    print("pushed")


if __name__ == "__main__":
    main()
