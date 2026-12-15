# Host, libvirt, names, TLS

Part of [../SPEC.md](../SPEC.md).

## Layout in git

Everything is under `linux/fedora/lab/`: the spec, and one Ansible tree `ansible/`.

- `playbooks/host`, `roles/host`: the Fedora machine.
- `playbooks/infra`, `roles/infra`: infra-vm.
- `playbooks/apps`, `roles/apps`: apps-vm.
- `playbooks/ci`, `roles/ci`: ci-vm.
- `roles/common`: `tls`, `upgrades`, `guest_agent`, and `firewall` (one role, a rules template per guest).
- `playbooks/site.yml`, `playbooks/verify.yml`: the single run and the acceptance play.

`roles_path` searches the five role directories, so a play names a role `gitea` or `libvirt`. Host setup scripts outside this tree stay where they are.

## The single run

```bash
cd lab/ansible
ansible-galaxy collection install -r requirements.yml
ansible-playbook playbooks/site.yml -K --ask-vault-pass
```

`site.yml` imports, in order: `host/libvirt.yml`, `host/up.yml`, `host/mkcert.yml`, `infra/main.yml`, `ci/main.yml`, `apps/main.yml`, `verify.yml`. Each play still runs alone for a partial change. Run as the login user so mkcert uses that user's CA. `host/down.yml` is never imported by `site.yml`.

## Tools

Use the stock tool that owns the job. No custom installer, supervisor, or retention loop.

- A person runs only `ansible-playbook`. A helper script inside a role is allowed where no stock module does the job (Gitea, Verdaccio, Kellnr, and Zot bootstrap; the FORWARD helper). Ansible installs and calls it.
- Where a module exists, use it: `ansible.posix.firewalld` and not `firewall-cmd` in a shell task, `uri` and `assert` in `verify.yml`. `ansible.posix.firewalld` 2.2.2 cannot define a firewalld policy, so the docker-to-lab policy is a file in `/etc/firewalld/policies` and a `systemd` reload.
- A new service is a file in a play, not a new `.sh`.
- Collections: `community.libvirt`, `ansible.posix`, and `community.crypto`, pinned in `ansible/requirements.yml`.
- Do not shell out to `virsh`. `qemu-img create -b` stays a command task: `virt_volume` clones a pool volume and does not create a backing file.
- Terraform, OpenTofu, and Pulumi are out: one host needs no state file, and a `running` flag would start guests that `down.yml` stopped.

## Secrets

- `ansible/group_vars/all/vault.yml` is an `ansible-vault` file in git. It holds the Cloudflare tunnel token.
- The vault password is asked at run time. No password file and no plaintext key is stored in the Fedora home directory.
- `site.yml` fails at its first play when a vault variable is missing or still `CHANGE_ME`.
- Passwords and tokens of Gitea, Verdaccio, Kellnr, Zot, and the Compose apps are generated once on the guest and are not in git.
- Nothing reads `~/.local/share/lab/rebuild-secrets`.
- The infra play creates one SSH key pair per Compose project on infra-vm once, `/etc/lab/hostaccess/deploy-nadom` and `/etc/lab/hostaccess/deploy-notebook`, and writes each private half to repository secret `DEPLOY_SSH_KEY` of its own repository, never to the organization. The apps play authorizes each public half for user `deploy` on apps-vm with a forced command that names the project, see [ci-deploy.md](ci-deploy.md). The private keys are never on the Fedora host.

## Virtualization

KVM and libvirt are already on the host. The host play installs `python3-libvirt`, `python3-lxml`, `python3-pycdlib`, and `qemu-img`. Nested KVM is on; guest k3s does not need it, and nobody should change it for this design.

- Inputs are in `roles/host/libvirt/files/`: `network.xml`, `guests.tsv`, `user-data.yaml.tpl`, `debian-12-image.txt`.
- If the qcow2 on disk exists and its SHA-512 differs from the pin, the play fails and does not replace the file.
- `host/libvirt.yml` defines the network, the image, and the three guests. It does not start them.
- `host/up.yml` and `host/down.yml` start and shut down the guests.
- A larger `disk_gib` in `guests.tsv` grows the disk of a defined guest: `libvirt.yml` grows the qcow2 (`virsh blockresize` while it runs), `up.yml` grows partition 1 and the ext4 root inside. A smaller `disk_gib` fails the play. The qcow2 files are thin, so a large virtual size costs host disk only as the guest writes.
- The guest disk has `discard="unmap"`, so space freed inside a guest goes back to the host. `libvirt.yml` adds it to the stored XML of a defined guest without stopping it; it applies at the next cold start (`down.yml`, then `up.yml`). `up.yml` trims the root filesystem of each guest.
- A guest that crashes is restarted (`on_crash` `restart`).
- All three guests autostart with the host. `down.yml` stops them until the next boot. A later `libvirt.yml` run does not start a guest that `down.yml` stopped.
- Host RAM is about 62 GiB. The guests take 28 GiB, `melnykov` about 19 GiB.

## melnykov guard

`melnykov` is an Ubuntu desktop domain on the same libvirt (`qemu:///system`), described in `docs/how-to-kvm-desktop.md`. It uses user-mode NAT, so the lab bridge and the FORWARD rules do not carry its traffic.

- Every libvirt task names its target: domain `infra-vm`, `apps-vm`, or `ci-vm`, network `lab`, pool `lab-images`. No task loops over all defined domains to change them.
- Preflight: the play fails when `guests.tsv` contains a name other than `infra-vm`, `apps-vm`, and `ci-vm`.
- The first play of `site.yml` records the state and the inactive XML of `melnykov`. `verify.yml` compares them and fails on any difference. When the domain is not defined, the check passes.
- No task restarts `virtqemud`, `libvirtd`, or `virtnetworkd`.
- `restorecon -R` runs only on `/var/lib/libvirt/images/lab`.
- `down.yml` names its targets and never stops `melnykov`.

## Network

libvirt NAT, bridge `virbr-lab`. DHCP host changes use `community.libvirt.virt_net` with `command: modify`, which updates a live network. A change to the bridge, gateway, or DHCP range is applied only when no domain uses the network. No bridge into the home LAN. No SSH local-forward as the access path.

Host Docker sets the iptables FORWARD policy to DROP. Lab egress is an ACCEPT for `virbr-lab` in that same chain (`allow-forward.sh`, installed as `/usr/local/sbin/lab-allow-forward.sh`). An earlier nftables accept does not override that DROP. The libvirt network hook runs the helper when network `lab` starts. Host k3s was removed on 2026-12-13. Pod and Service CIDRs are not the lab subnet. The limits on that ACCEPT are in [network-security.md](network-security.md).

## Names

| Name | Target |
| --- | --- |
| `git.lab.local` | Gitea UI and Gitea Packages OCI, infra-vm |
| `npm.lab.local` | Verdaccio, infra-vm |
| `cargo.lab.local` | Kellnr, infra-vm |
| `zot.lab.local` | Zot, infra-vm |
| `nadom.lab.local`, `notebook.lab.local` | Traefik Ingress on apps-vm to Compose ports `192.168.130.20:9002` and `:9001` |

New k3s apps get no `/etc/hosts` line. The laptop resolves `<prefix>[-staging]-<role>.192.168.130.20.sslip.io`. The prefix is the repo key in `scripts/dev/dev-domains.conf`. Staging and prod share one Traefik and one IP, so the staging label is inside the name.

## TLS

mkcert on the host, with the existing `26_mkcert.sh` CA.

- Certificate `cert.pem` covers the four infra names. Only infra-vm gets its key; Caddy terminates TLS with it. Compose backends listen on the guest internal network only.
- A separate pair, `apps-cert.pem` and `apps-key.pem`, covers `nadom.lab.local` and `notebook.lab.local`. Only apps-vm gets it, as Secret `lab-tls` in namespace `compose`. apps-vm never holds the key of an infra name.
- A second pair, `sslip-cert.pem` and `sslip-key.pem`, covers `*.192.168.130.20.sslip.io`. The apps play stores it as secret `lab-sslip-tls` in `kube-system` and sets it as Traefik's default certificate with a `HelmChartConfig` at `/var/lib/rancher/k3s/server/manifests/traefik-config.yaml`.
- The Traefik Service stays `LoadBalancer`. Do not set `service.type` in that file. The same file sets `service.spec.externalTrafficPolicy: Local`, see [network-security.md](network-security.md#k3s).
- No cert-manager, no Let's Encrypt. Do not turn on a global HTTP-to-HTTPS redirect: the tunnel origin is HTTP.
- Running the host mkcert play again does not remove client tokens.
