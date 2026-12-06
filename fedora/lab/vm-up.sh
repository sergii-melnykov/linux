#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root: sudo bash $0" >&2
  exit 1
fi

VIRSH=(virsh -c qemu:///system)

start_domain() {
  local name="$1"
  local state
  if ! "${VIRSH[@]}" dominfo "${name}" >/dev/null 2>&1; then
    echo "domain ${name} is not defined; phase 2 creates the guests" >&2
    exit 1
  fi
  state="$("${VIRSH[@]}" domstate "${name}" | tr -d '[:space:]')"
  if [[ "${state}" == "running" ]]; then
    echo "${name} already running"
    return 0
  fi
  "${VIRSH[@]}" start "${name}"
}

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "${SCRIPT_DIR}/allow-forward.sh"

start_domain infra-vm
start_domain apps-vm
