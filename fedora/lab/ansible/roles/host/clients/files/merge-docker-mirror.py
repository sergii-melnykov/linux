#!/usr/bin/env python3
"""Add the Zot pull-through mirror to the host Docker daemon. Keep every other key."""

import json
import pathlib
import sys

MIRROR = "https://zot.lab.local"


def main():
    path = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "/etc/docker/daemon.json")
    data = {}
    mode = 0o644
    if path.exists():
        mode = path.stat().st_mode & 0o777
        raw = path.read_text().strip()
        if raw:
            data = json.loads(raw)
    mirrors = list(data.get("registry-mirrors") or [])
    if MIRROR in mirrors:
        print("unchanged")
        return
    mirrors.append(MIRROR)
    data["registry-mirrors"] = mirrors
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2) + "\n")
    path.chmod(mode)
    print("changed")


if __name__ == "__main__":
    main()
