#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

python3 - "${SCRIPT_DIR}" <<'PY'
import pathlib
import sys
import xml.etree.ElementTree as ET

root = pathlib.Path(sys.argv[1])
errors = []

tpl = (root / "user-data.yaml.tpl").read_text()
for needle in (
    "#cloud-config",
    "hostname: @HOSTNAME@",
    "package_update: true",
    "NOPASSWD:ALL",
    "docker.io",
    "@USER@",
    "@SSH_PUBKEY@",
    "systemctl, enable, --now, docker",
):
    if needle not in tpl:
        errors.append(f"user-data.yaml.tpl missing {needle!r}")

expected = {
    "infra-vm": ("4", "8192", "100", "52:54:00:1a:b0:10", "192.168.130.10"),
    "apps-vm": ("6", "12288", "80", "52:54:00:1a:b0:20", "192.168.130.20"),
}

rows = {}
for line in (root / "guests.tsv").read_text().splitlines():
    if not line or line.startswith("name\t"):
        continue
    name, vcpus, memory, disk, mac, ip = line.split("\t")
    rows[name] = (vcpus, memory, disk, mac.lower(), ip)

if set(rows) != set(expected):
    errors.append(f"guest names {sorted(rows)} != {sorted(expected)}")
for name, want in expected.items():
    if name in rows and rows[name] != want:
        errors.append(f"{name} row {rows[name]} != {want}")

net = {}
xml = ET.parse(root / "network.xml").getroot()
for host in xml.iter("host"):
    name = host.get("name")
    net[name] = (host.get("mac", "").lower(), host.get("ip"))

for name, (_v, _m, _d, mac, ip) in rows.items():
    if name not in net:
        errors.append(f"{name} missing from network.xml")
        continue
    if net[name] != (mac, ip):
        errors.append(f"{name} network.xml {net[name]} != guests.tsv {(mac, ip)}")

fwd = (root / "allow-forward.sh").read_text()
for needle in (
    "virbr-lab",
    "iptables -C FORWARD",
    "-i \"${BRIDGE}\" -j ACCEPT",
    "-o \"${BRIDGE}\" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT",
    "earlier nftables hook is not final",
):
    if needle not in fwd:
        errors.append(f"allow-forward.sh missing {needle!r}")

ensure_net = (root / "ensure-net.sh").read_text()
for needle in (
    "/usr/local/sbin/lab-allow-forward.sh",
    "ExecStartPost=/usr/local/sbin/lab-allow-forward.sh",
):
    if needle not in ensure_net:
        errors.append(f"ensure-net.sh missing {needle!r}")

vms = (root / "ensure-vms.sh").read_text()
for needle in (
    'if [[ "${name}" == "infra-vm" ]]; then\n    "${VIRSH[@]}" autostart "${name}"',
    '"${VIRSH[@]}" autostart --disable "${name}"',
    "systemctl enable virtqemud.service",
):
    if needle not in vms:
        errors.append(f"ensure-vms.sh missing {needle!r}")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("guest assets ok")
PY
