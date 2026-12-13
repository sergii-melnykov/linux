#!/usr/bin/env bash
# libvirt network hook: re-apply lab forwarding after libvirt rebuilds its nft table.
# Args: <network> <action> <sub-action>. Runs detached so libvirt does not wait on it.
if [[ "${1:-}" == "lab" && "${2:-}" == "started" ]]; then
  ( sleep 3; /usr/local/sbin/lab-allow-forward.sh ) >/dev/null 2>&1 &
fi
exit 0
