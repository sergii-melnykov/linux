#!/usr/bin/env python3
"""Set discard="unmap" on the vda driver in the stored XML of one lab guest.

Prints "changed" when the stored XML was rewritten, "ok" when it already had
the option. Only the stored config changes: a running guest keeps running and
takes the option at its next cold start. Without it QEMU drops every trim from
the guest and the qcow2 never gives space back to the host.
"""

import sys

import libvirt
from lxml import etree

LAB_GUESTS = ("infra-vm", "apps-vm", "ci-vm")


def main():
    name = sys.argv[1]
    if name not in LAB_GUESTS:
        sys.exit(f"refusing domain {name}: not a lab guest")
    conn = libvirt.open("qemu:///system")
    try:
        dom = conn.lookupByName(name)
        root = etree.fromstring(dom.XMLDesc(libvirt.VIR_DOMAIN_XML_INACTIVE))
        drivers = root.xpath("devices/disk[@device='disk'][target/@dev='vda']/driver")
        if len(drivers) != 1:
            sys.exit(f"domain {name}: expected one vda disk driver, found {len(drivers)}")
        driver = drivers[0]
        if driver.get("discard") == "unmap":
            print("ok")
            return
        driver.set("discard", "unmap")
        conn.defineXML(etree.tostring(root, encoding="unicode"))
        print("changed")
    finally:
        conn.close()


if __name__ == "__main__":
    main()
