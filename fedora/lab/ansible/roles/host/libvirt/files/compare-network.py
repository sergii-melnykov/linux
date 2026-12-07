#!/usr/bin/env python3
import sys
import xml.etree.ElementTree as ET


def snapshot(path):
    root = ET.parse(path).getroot()
    forward = root.find("forward")
    bridge = root.find("bridge")
    ip = root.find("ip")
    dhcp_range = ip.find("dhcp/range") if ip is not None else None
    return {
        "forward": None if forward is None else forward.get("mode"),
        "bridge": None if bridge is None else bridge.get("name"),
        "address": None if ip is None else ip.get("address"),
        "netmask": None if ip is None else ip.get("netmask"),
        "range_start": None if dhcp_range is None else dhcp_range.get("start"),
        "range_end": None if dhcp_range is None else dhcp_range.get("end"),
    }


wanted = snapshot(sys.argv[1])
live = snapshot(sys.argv[2])
print("same" if wanted == live else "structural")
