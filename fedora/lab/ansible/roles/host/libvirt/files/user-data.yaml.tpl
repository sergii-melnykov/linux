#cloud-config
hostname: @HOSTNAME@
create_hostname_file: true
package_update: true
ssh_pwauth: false
groups:
  - docker
users:
  - name: @USER@
    groups: [docker]
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    shell: /bin/bash
    lock_passwd: true
    ssh_authorized_keys:
      - "@SSH_PUBKEY@"
packages:
  - docker.io
  - qemu-guest-agent
runcmd:
  - [systemctl, enable, --now, docker]
  - [systemctl, enable, --now, qemu-guest-agent]
