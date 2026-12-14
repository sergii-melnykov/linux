#!/usr/bin/env python3
"""Remove the Zot mirror from the host Docker daemon. Keep every other key.

Zot keeps each upstream under its own prefix (docker/, ghcr/, mcr/), and dockerd
cannot rewrite a mirror path, so the mirror would only return errors.
"""

import json
import pathlib
import sys

MIRROR = "https://zot.lab.local"


def main():
    path = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "/etc/docker/daemon.json")
    if not path.exists():
        print("unchanged")
        return
    raw = path.read_text().strip()
    data = json.loads(raw) if raw else {}
    mirrors = list(data.get("registry-mirrors") or [])
    if MIRROR not in mirrors:
        print("unchanged")
        return
    mirrors.remove(MIRROR)
    if mirrors:
        data["registry-mirrors"] = mirrors
    else:
        data.pop("registry-mirrors")
    mode = path.stat().st_mode & 0o777
    path.write_text(json.dumps(data, indent=2) + "\n")
    path.chmod(mode)
    print("changed")


if __name__ == "__main__":
    main()
