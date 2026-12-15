#!/usr/bin/env python3
"""Set <on_crash>restart</on_crash> in the stored XML of one lab guest.

Prints "changed" when the stored XML was rewritten, "ok" when it already had
the value. Only the stored config changes: a running guest keeps running and
takes the value at its next cold start. With "destroy" a guest that crashes
stays off until someone starts it.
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
        nodes = root.xpath("on_crash")
        if len(nodes) != 1:
            sys.exit(f"domain {name}: expected one on_crash element, found {len(nodes)}")
        if nodes[0].text == "restart":
            print("ok")
            return
        nodes[0].text = "restart"
        conn.defineXML(etree.tostring(root, encoding="unicode"))
        print("changed")
    finally:
        conn.close()


if __name__ == "__main__":
    main()
