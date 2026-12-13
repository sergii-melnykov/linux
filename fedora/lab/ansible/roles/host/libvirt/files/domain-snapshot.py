#!/usr/bin/env python3
"""Print the state and inactive XML of one libvirt domain as JSON.

Read-only. Used to prove that a run did not touch a domain outside the lab.
community.libvirt has no way to read the inactive XML, and plays do not call virsh.
"""

import json
import sys

import libvirt


def main():
    name = sys.argv[1]
    conn = libvirt.openReadOnly("qemu:///system")
    try:
        try:
            dom = conn.lookupByName(name)
        except libvirt.libvirtError as exc:
            if exc.get_error_code() == libvirt.VIR_ERR_NO_DOMAIN:
                json.dump({"defined": False, "state": None, "xml": None}, sys.stdout)
                print()
                return
            raise
        state, _reason = dom.state()
        json.dump(
            {
                "defined": True,
                "state": state,
                "autostart": bool(dom.autostart()),
                "xml": dom.XMLDesc(libvirt.VIR_DOMAIN_XML_INACTIVE),
            },
            sys.stdout,
        )
        print()
    finally:
        conn.close()


if __name__ == "__main__":
    main()
