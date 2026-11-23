#!/usr/bin/env bash
# VirtualBox + Secure Boot MOK key for signed kernel modules (optional; not run by setup.sh)
set -e

if [[ $EUID -ne 0 ]]; then
   echo "This script must be run with sudo:"
   echo "sudo bash install-virtualbox.sh"
   exit 1
fi

echo "📦 Installing VirtualBox..."
dnf install -y akmods kernel-devel kernel-headers gcc make perl elfutils-libelf-devel

dnf install -y VirtualBox

echo ""
echo "📝 Creating MOK key for Secure Boot..."
mkdir -p /root/secureboot
cd /root/secureboot

openssl req -new -x509 \
  -newkey rsa:2048 \
  -nodes \
  -days 3650 \
  -subj "/CN=VirtualBoxModule/" \
  -keyout MOK.key \
  -out MOK.crt

echo ""
echo "📄 Converting certificate to DER format..."
openssl x509 -in MOK.crt -outform DER -out MOK.der

echo ""
echo "🔏 Importing key into MOK..."
mokutil --import /root/secureboot/MOK.der

echo "👉 After reboot, select 'Enroll MOK' → 'Continue' → Enter password"
echo "⚠️ System will reboot after install"


echo ""
echo "⚙️ Rebuilding kernel modules..."
akmods --force
modprobe vboxdrv || true
