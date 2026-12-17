#!/usr/bin/env bash
# Run one heavy build command at a time on this host, at low priority.
#
# Usage: with-build-lock.sh <command> [args...]
#
# Every Tiltfile runs its host cargo build through this script, so the builds of several
# repositories take turns instead of loading every core at once. cargo gets half of the cores
# unless CARGO_BUILD_JOBS is already set.
set -euo pipefail

if [[ $# -eq 0 ]]; then
  echo "usage: $(basename "$0") <command> [args...]" >&2
  exit 2
fi

lock_file="${XDG_RUNTIME_DIR:-/tmp}/fedora-dev-build.lock"

if [[ -z "${CARGO_BUILD_JOBS:-}" ]]; then
  cores="$(nproc 2>/dev/null || echo 4)"
  jobs=$((cores / 2))
  if [[ ${jobs} -lt 1 ]]; then jobs=1; fi
  export CARGO_BUILD_JOBS="${jobs}"
fi

exec flock "${lock_file}" nice -n 10 "$@"
