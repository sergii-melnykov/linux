#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root: sudo bash $0" >&2
  exit 1
fi

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NETWORK_XML="${SCRIPT_DIR}/network.xml"
VIRSH=(virsh -c qemu:///system)
NETWORK=lab
IMAGES_DIR=/var/lib/libvirt/images/lab

host_keys() {
  python3 - "$1" <<'PY'
import sys
import xml.etree.ElementTree as ET

root = ET.parse(sys.argv[1]).getroot()
rows = []
for host in root.iter("host"):
    mac = host.get("mac")
    ip = host.get("ip")
    if not mac or not ip:
        continue
    rows.append(f"{mac} {ip} {host.get('name', '')}")
print("\n".join(sorted(rows)))
PY
}

network_active() {
  local info
  info="$("${VIRSH[@]}" net-info "${NETWORK}")"
  [[ "${info}" == *"Active:"*"yes"* ]]
}

domains_on_lab() {
  local name xml
  while IFS= read -r name; do
    [[ -z "${name}" ]] && continue
    xml="$("${VIRSH[@]}" dumpxml "${name}")"
    if [[ "${xml}" =~ network=[\'\"]${NETWORK}[\'\"] ]]; then
      printf '%s\n' "${name}"
    fi
  done < <("${VIRSH[@]}" list --all --name)
}

# libvirt 12 rejects a second net-define when the XML has no uuid
# ("network already exists"). Define only if the network is absent.
# Replace it only when the DHCP hosts differ and no domain uses the network.
replace_network() {
  if network_active; then
    "${VIRSH[@]}" net-destroy "${NETWORK}"
  fi
  "${VIRSH[@]}" net-undefine "${NETWORK}"
  "${VIRSH[@]}" net-define "${NETWORK_XML}" --validate
  "${VIRSH[@]}" net-start "${NETWORK}"
}

if "${VIRSH[@]}" net-info "${NETWORK}" >/dev/null 2>&1; then
  live="$(mktemp)"
  trap 'rm -f "${live}"' EXIT
  "${VIRSH[@]}" net-dumpxml "${NETWORK}" >"${live}"
  if [[ "$(host_keys "${NETWORK_XML}")" != "$(host_keys "${live}")" ]]; then
    mapfile -t attached < <(domains_on_lab)
    if ((${#attached[@]} > 0)); then
      echo "DHCP hosts in ${NETWORK} differ from ${NETWORK_XML}, and these domains use it: ${attached[*]}" >&2
      echo "Refusing to restart the network." >&2
      exit 1
    fi
    replace_network
  elif ! network_active; then
    "${VIRSH[@]}" net-start "${NETWORK}"
  fi
else
  "${VIRSH[@]}" net-define "${NETWORK_XML}" --validate
  "${VIRSH[@]}" net-start "${NETWORK}"
fi

"${VIRSH[@]}" net-autostart "${NETWORK}"
mkdir -p "${IMAGES_DIR}"

# systemd (init_t) cannot execute this script from a home directory
# (user_home_t, and /home/sergii is mode 700). Install a copy it can run.
install -d /usr/local/sbin
install -m 0755 "${SCRIPT_DIR}/allow-forward.sh" /usr/local/sbin/lab-allow-forward.sh
if command -v restorecon >/dev/null 2>&1; then
  restorecon -F /usr/local/sbin/lab-allow-forward.sh || true
fi
bash /usr/local/sbin/lab-allow-forward.sh

UNIT=/etc/systemd/system/lab-forward.service
cat >"${UNIT}" <<EOF
[Unit]
Description=Accept forwarded traffic for the libvirt lab bridge
After=network-online.target firewalld.service k3s.service
Before=virtqemud.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lab-allow-forward.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

# k3s restart rewrites FORWARD. A oneshot that is already active does not
# run again, so re-apply from the k3s unit itself.
mkdir -p /etc/systemd/system/k3s.service.d
cat >/etc/systemd/system/k3s.service.d/lab-forward.conf <<EOF
[Service]
ExecStartPost=/usr/local/sbin/lab-allow-forward.sh
EOF

systemctl daemon-reload
systemctl enable lab-forward.service
systemctl restart lab-forward.service
echo "network ${NETWORK} active; images ${IMAGES_DIR}"
