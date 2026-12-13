#!/usr/bin/env bash
# Host k3s sets the iptables FORWARD policy to DROP. That chain is the last
# forward hook, and an accept in an earlier nftables hook is not final: the
# DROP policy still sees the packet. Accept virbr-lab inside this same chain.
# k3s may insert its own rules later; -I keeps these at the front, and
# -C makes a second run a no-op.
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
# Docker containers (devcontainers) reach the lab VMs through docker0. libvirt's own nft
# table rejects every new connection into the lab bridge (guest_input), and firewalld's
# libvirt zone does not forward. Insert an accept for docker0 -> virbr-lab in guest_input.
# libvirt recreates that table when the network starts, so the libvirt network hook
# (libvirt-network-hook.sh) runs this script again on every start. -C-style check keeps it idempotent.
LAB_NET=192.168.130.0/24
if nft list chain ip libvirt_network guest_input >/dev/null 2>&1; then
  if ! nft list chain ip libvirt_network guest_input | grep -q "iifname \"docker0\" oifname \"${BRIDGE}\""; then
    nft insert rule ip libvirt_network guest_input \
      iifname docker0 oifname "${BRIDGE}" ip daddr "${LAB_NET}" accept
  fi
fi
echo "forwarding allowed for ${BRIDGE}"
