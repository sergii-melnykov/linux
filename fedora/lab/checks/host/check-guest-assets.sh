#!/usr/bin/env bash
set -euo pipefail

LAB_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${LAB_DIR}" <<'PY'
import pathlib
import sys
import xml.etree.ElementTree as ET

root = pathlib.Path(sys.argv[1])
errors = []

host_files = root / "ansible/roles/host/libvirt/files"
tpl = (host_files / "user-data.yaml.tpl").read_text()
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
    "infra-vm": ("4", "8192", "150", "52:54:00:1a:b0:10", "192.168.130.10"),
    "apps-vm": ("6", "12288", "80", "52:54:00:1a:b0:20", "192.168.130.20"),
}

rows = {}
for line in (host_files / "guests.tsv").read_text().splitlines():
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
xml = ET.parse(host_files / "network.xml").getroot()
for host in xml.iter("host"):
    name = host.get("name")
    net[name] = (host.get("mac", "").lower(), host.get("ip"))

for name, (_v, _m, _d, mac, ip) in rows.items():
    if name not in net:
        errors.append(f"{name} missing from network.xml")
        continue
    if net[name] != (mac, ip):
        errors.append(f"{name} network.xml {net[name]} != guests.tsv {(mac, ip)}")

fwd = (host_files / "allow-forward.sh").read_text()
for needle in (
    "virbr-lab",
    "iptables -C FORWARD",
    "-i \"${BRIDGE}\" -j ACCEPT",
    "-o \"${BRIDGE}\" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT",
    "earlier nftables hook is not final",
):
    if needle not in fwd:
        errors.append(f"allow-forward.sh missing {needle!r}")

role = "\n".join(
    (root / name).read_text()
    for name in (
        "ansible/roles/host/libvirt/tasks/main.yml",
        "ansible/roles/host/libvirt/tasks/guest.yml",
    )
)
for needle in (
    "community.libvirt.virt_net",
    "command: modify",
    "state: present",
    'checksum: "sha512:{{ debian_sha512 }}"',
    "name: Autostart both guests\n  community.libvirt.virt:\n    name: \"{{ item.name }}\"\n    autostart: true",
    "name: virtqemud.service",
    "/usr/local/sbin/lab-allow-forward.sh",
    "ExecStartPost=/usr/local/sbin/lab-allow-forward.sh",
    "-B",
    "qcow2",
):
    if needle not in role:
        errors.append(f"ansible/roles/host/libvirt/tasks missing {needle!r}")

define_play = (root / "ansible/playbooks/host/libvirt.yml").read_text()
for needle in ("hosts: hypervisor", "libvirt"):
    if needle not in define_play:
        errors.append(f"ansible/playbooks/host/libvirt.yml missing {needle!r}")
if "state: running" in define_play:
    errors.append("ansible/playbooks/host/libvirt.yml sets state: running")

up = (root / "ansible/playbooks/host/up.yml").read_text()
down = (root / "ansible/playbooks/host/down.yml").read_text()
if "state: running" not in up:
    errors.append("ansible/playbooks/host/up.yml missing state: running")
if "state: shutdown" not in down:
    errors.append("ansible/playbooks/host/down.yml missing state: shutdown")
for name in rows:
    if name not in up:
        errors.append(f"ansible/playbooks/host/up.yml missing {name}")
    if name not in down:
        errors.append(f"ansible/playbooks/host/down.yml missing {name}")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("guest assets ok")
PY
