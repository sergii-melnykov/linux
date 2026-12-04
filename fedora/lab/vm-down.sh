#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root: sudo bash $0" >&2
  exit 1
fi

VIRSH=(virsh -c qemu:///system)

stop_domain() {
  local name="$1"
  local state
  if ! "${VIRSH[@]}" dominfo "${name}" >/dev/null 2>&1; then
    echo "domain ${name} is not defined; phase 2 creates the guests" >&2
    exit 1
  fi
  state="$("${VIRSH[@]}" domstate "${name}" | tr -d '[:space:]')"
  if [[ "${state}" == "shutoff" ]]; then
    echo "${name} already shut off"
    return 0
  fi
  "${VIRSH[@]}" shutdown "${name}"
}

stop_domain infra-vm
stop_domain apps-vm
