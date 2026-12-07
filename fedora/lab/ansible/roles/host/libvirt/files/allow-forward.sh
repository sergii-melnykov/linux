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
echo "forwarding allowed for ${BRIDGE}"
