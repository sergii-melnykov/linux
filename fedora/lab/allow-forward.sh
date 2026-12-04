#!/usr/bin/env bash
# Host k3s sets iptables FORWARD policy DROP. libvirt's nft rules then never
# see packets from virbr-lab, so guests have no egress. Accept that bridge
# before the kube rules.
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root: sudo bash $0" >&2
  exit 1
fi

BRIDGE=virbr-lab

add_forward() {
  if iptables -C FORWARD "$@" >/dev/null 2>&1; then
    return 0
  fi
  iptables -I FORWARD 1 "$@"
}

add_forward -i "${BRIDGE}" -j ACCEPT
add_forward -o "${BRIDGE}" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
echo "forwarding allowed for ${BRIDGE}"
