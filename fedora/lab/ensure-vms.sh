#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root: sudo bash $0" >&2
  exit 1
fi

if [[ -z "${SUDO_USER:-}" || "${SUDO_USER}" == "root" ]]; then
  if [[ -n "${PKEXEC_UID:-}" ]]; then
    SUDO_USER="$(id -nu "${PKEXEC_UID}")"
  fi
fi

if [[ -z "${SUDO_USER:-}" || "${SUDO_USER}" == "root" ]]; then
  echo "Run with sudo from the login account so the guest user and SSH key can be set." >&2
  exit 1
fi

PUBKEY="/home/${SUDO_USER}/.ssh/id_ed25519.pub"
if [[ ! -f "${PUBKEY}" ]]; then
  echo "Missing ${PUBKEY}" >&2
  exit 1
fi

SCRIPT_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VIRSH=(virsh -c qemu:///system)
IMAGES_DIR=/var/lib/libvirt/images/lab
IMAGE_NAME=debian-12-generic-amd64.qcow2
IMAGE_URL="https://cloud.debian.org/images/cloud/bookworm/latest/${IMAGE_NAME}"
SUMS_URL=https://cloud.debian.org/images/cloud/bookworm/latest/SHA512SUMS
PIN="${SCRIPT_DIR}/debian-12-image.txt"
GUESTS="${SCRIPT_DIR}/guests.tsv"
TEMPLATE="${SCRIPT_DIR}/user-data.yaml.tpl"
NETWORK=lab
CIDATA="${IMAGES_DIR}/cidata"

if ! command -v virt-install >/dev/null 2>&1; then
  dnf install -y virt-install
fi

if ! "${VIRSH[@]}" uri >/dev/null 2>&1; then
  if systemctl cat virtqemud.socket >/dev/null 2>&1; then
    systemctl enable --now virtqemud.socket
  elif systemctl cat libvirtd.socket >/dev/null 2>&1; then
    systemctl enable --now libvirtd.socket
  fi
fi

if ! "${VIRSH[@]}" uri >/dev/null 2>&1; then
  echo "libvirt qemu is not running" >&2
  exit 1
fi

if systemctl cat virtqemud.service >/dev/null 2>&1; then
  systemctl enable virtqemud.service
fi

network_active() {
  local info
  info="$("${VIRSH[@]}" net-info "${NETWORK}" 2>/dev/null || true)"
  [[ "${info}" == *"Active:"*"yes"* ]]
}

if ! network_active; then
  echo "network ${NETWORK} is not active. Run: sudo bash ${SCRIPT_DIR}/ensure-net.sh" >&2
  exit 1
fi

bash "${SCRIPT_DIR}/allow-forward.sh"

mkdir -p "${IMAGES_DIR}" "${CIDATA}"

sha512_of() {
  sha512sum "$1" | awk '{print $1}'
}

sha512_named() {
  awk -v name="$2" '$2 == name { print $1 }' "$1"
}

write_pin() {
  local hash="$1" tmp
  tmp="$(mktemp "${SCRIPT_DIR}/debian-12-image.txt.XXXXXX")"
  cat >"${tmp}" <<EOF
file=${IMAGE_NAME}
sha512=${hash}
url=${IMAGE_URL}
EOF
  chown --reference="${GUESTS}" "${tmp}"
  mv -f "${tmp}" "${PIN}"
}

ensure_base_image() {
  local dest="${IMAGES_DIR}/${IMAGE_NAME}" hash pinned sums work
  if [[ -f "${PIN}" ]]; then
    pinned="$(awk -F= '$1=="sha512" { print $2 }' "${PIN}")"
  else
    pinned=""
  fi

  if [[ -f "${dest}" && -n "${pinned}" ]]; then
    hash="$(sha512_of "${dest}")"
    if [[ "${hash}" != "${pinned}" ]]; then
      echo "base image sha512 does not match ${PIN}" >&2
      exit 1
    fi
    echo "base image matches ${PIN}"
    return 0
  fi

  work="$(mktemp -d)"
  curl -fsSL -o "${work}/SHA512SUMS" "${SUMS_URL}"
  sums="$(sha512_named "${work}/SHA512SUMS" "${IMAGE_NAME}")"
  if [[ -z "${sums}" ]]; then
    echo "SHA512SUMS has no ${IMAGE_NAME}" >&2
    rm -rf "${work}"
    exit 1
  fi

  if [[ ! -f "${dest}" ]]; then
    echo "downloading ${IMAGE_URL}"
    curl -fsSL -o "${work}/${IMAGE_NAME}" "${IMAGE_URL}"
    hash="$(sha512_of "${work}/${IMAGE_NAME}")"
    if [[ "${hash}" != "${sums}" ]]; then
      echo "SHA512 mismatch for ${IMAGE_NAME}" >&2
      rm -rf "${work}"
      exit 1
    fi
    if [[ -n "${pinned}" && "${pinned}" != "${hash}" ]]; then
      echo "${PIN} does not match ${IMAGE_URL}" >&2
      rm -rf "${work}"
      exit 1
    fi
    install -m 0644 "${work}/${IMAGE_NAME}" "${dest}"
  else
    hash="$(sha512_of "${dest}")"
    if [[ "${hash}" != "${sums}" ]]; then
      echo "base image exists but does not match upstream SHA512SUMS; refusing to replace it" >&2
      rm -rf "${work}"
      exit 1
    fi
  fi
  rm -rf "${work}"

  if [[ ! -f "${PIN}" ]]; then
    write_pin "${hash}"
  fi
}

render_user_data() {
  local name="$1" dest="$2" key
  key="$(tr -d '\n' <"${PUBKEY}")"
  python3 - "${TEMPLATE}" "${dest}" "${name}" "${SUDO_USER}" "${key}" <<'PY'
import pathlib
import sys

tpl, dest, hostname, user, key = sys.argv[1:]
text = pathlib.Path(tpl).read_text()
for needle in ("@HOSTNAME@", "@USER@", "@SSH_PUBKEY@"):
    if needle not in text:
        raise SystemExit(f"template missing {needle}")
out = (
    text.replace("@HOSTNAME@", hostname)
    .replace("@USER@", user)
    .replace("@SSH_PUBKEY@", key)
)
pathlib.Path(dest).write_text(out)
PY
}

write_meta_data() {
  local name="$1" dest="$2"
  printf 'instance-id: %s\nlocal-hostname: %s\n' "${name}" "${name}" >"${dest}"
}

write_network_config() {
  local dest="$1"
  cat >"${dest}" <<'EOF'
version: 2
ethernets:
  all-en:
    match:
      name: "en*"
    dhcp4: true
  all-eth:
    match:
      name: "eth*"
    dhcp4: true
EOF
}

mark_autostart() {
  local name="$1"
  if [[ "${name}" == "infra-vm" ]]; then
    "${VIRSH[@]}" autostart "${name}"
  else
    "${VIRSH[@]}" autostart --disable "${name}"
  fi
}

ensure_guest() {
  local name="$1" vcpus="$2" memory="$3" disk_gib="$4" mac="$5" ip="$6"
  local disk="${IMAGES_DIR}/${name}.qcow2"
  local user_data="${CIDATA}/${name}-user-data.yaml"
  local meta_data="${CIDATA}/${name}-meta-data"
  local network_config="${CIDATA}/${name}-network-config.yaml"
  local state current want

  if "${VIRSH[@]}" dominfo "${name}" >/dev/null 2>&1; then
    echo "domain ${name} already defined; disk left untouched"
    state="$("${VIRSH[@]}" domstate "${name}" | tr -d '[:space:]')"
    if [[ "${state}" != "running" ]]; then
      "${VIRSH[@]}" start "${name}"
    fi
    mark_autostart "${name}"
    return 0
  fi

  if [[ -e "${disk}" ]]; then
    echo "disk ${disk} exists but domain ${name} is not defined; refusing to overwrite" >&2
    exit 1
  fi

  # qemu-img 10.2: backing format is -B ( -F was removed after 10.0 ).
  qemu-img create -f qcow2 -b "${IMAGES_DIR}/${IMAGE_NAME}" -B qcow2 "${disk}" "${disk_gib}G"
  current="$(qemu-img info --output=json --force-share "${disk}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["virtual-size"])')"
  want=$((disk_gib * 1024 * 1024 * 1024))
  if [[ "${current}" -ne "${want}" ]]; then
    qemu-img resize -f qcow2 "${disk}" "${disk_gib}G"
  fi

  render_user_data "${name}" "${user_data}"
  write_meta_data "${name}" "${meta_data}"
  write_network_config "${network_config}"

  # virt-install(1): user-data= replaces generated user-data, so disable=on is ignored.
  # Autostart is set afterwards: infra-vm only. virt-install stays without --autostart.
  if ! virt-install \
    --connect qemu:///system \
    --name "${name}" \
    --memory "${memory}" \
    --vcpus "${vcpus}" \
    --disk "path=${disk},format=qcow2" \
    --osinfo debian12 \
    --network "network=${NETWORK},mac=${mac},model=virtio" \
    --import \
    --cloud-init "user-data=${user_data},meta-data=${meta_data},network-config=${network_config}" \
    --noautoconsole; then
    if ! "${VIRSH[@]}" dominfo "${name}" >/dev/null 2>&1; then
      rm -f "${disk}"
    fi
    echo "virt-install failed for ${name}" >&2
    exit 1
  fi
  mark_autostart "${name}"
  echo "domain ${name} started; DHCP lease ${ip}"
}

ensure_base_image

if command -v restorecon >/dev/null 2>&1; then
  restorecon -R "${IMAGES_DIR}" || true
fi

while IFS=$'\t' read -r name vcpus memory disk_gib mac ip; do
  [[ -z "${name}" || "${name}" == "name" ]] && continue
  ensure_guest "${name}" "${vcpus}" "${memory}" "${disk_gib}" "${mac}" "${ip}"
done <"${GUESTS}"

if command -v restorecon >/dev/null 2>&1; then
  restorecon -R "${IMAGES_DIR}" || true
fi

echo "guests defined"
