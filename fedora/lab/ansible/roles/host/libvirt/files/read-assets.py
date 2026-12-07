#!/usr/bin/env python3
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
pin = {}
for line in (root / "debian-12-image.txt").read_text().splitlines():
    if "=" not in line:
        continue
    key, value = line.split("=", 1)
    pin[key] = value

guests = []
for line in (root / "guests.tsv").read_text().splitlines():
    if not line or line.startswith("name\t"):
        continue
    name, vcpus, memory, disk, mac, ip = line.split("\t")
    guests.append(
        {
            "name": name,
            "vcpus": int(vcpus),
            "memory_mib": int(memory),
            "disk_gib": int(disk),
            "mac": mac,
            "ip": ip,
        }
    )

json.dump(
    {
        "image_name": pin["file"],
        "sha512": pin["sha512"],
        "url": pin["url"],
        "guests": guests,
    },
    sys.stdout,
)
print()
