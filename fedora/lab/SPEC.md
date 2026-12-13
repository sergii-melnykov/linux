# Lab VMs: infra + apps

A test lab for local development and for learning Ansible: two KVM guests on the Fedora 44 host (Alienware). This file holds the goal, the invariants, and the work list. Details live in `spec/`.

| File | Holds |
| --- | --- |
| [spec/host.md](spec/host.md) | Git layout, tools, libvirt, names, TLS, the single run, secrets, the `melnykov` guard |
| [spec/network-security.md](spec/network-security.md) | Threat model, host and guest firewall, k3s isolation, public tunnel |
| [spec/registries-auth.md](spec/registries-auth.md) | Gitea, Verdaccio, Kellnr, Zot, users, tokens, host client files |
| [spec/ci-deploy.md](spec/ci-deploy.md) | Act Runner, Compose apps, k3s app deploy, CloudNativePG |
| [spec/backup.md](spec/backup.md) | What goes to R2, what is not backed up, manual restore |
| [spec/context7.md](spec/context7.md) | Which docs to read before writing config |
| [spec/gaps.md](spec/gaps.md) | Where the code does not match the spec yet |

Status: phases 1–9 are in the tree. Revision 2 (this text) adds phases 11–17 and changes the backup scope. Phase 10 (host cutover) is not done.

## Problem

The Fedora host runs home k3s (hostkit), a Docker Registry on port 5000, and two Compose apps as systemd units. Those daemons, their data, and their firewall rules sit next to daily development. The lab moves them into two guests and adds a private + proxy stack for npm, Cargo, Docker, and Helm.

This configuration is a test bed. A later move to another machine, possibly with a virtual network, gets its own configuration and is not a goal here. Addresses and names stay literal in the files.

## Solution

Two Debian 12 guests under libvirt, NAT network `lab` (`192.168.130.0/24`), static leases, `*.lab.local` names in the host `/etc/hosts`, mkcert TLS.

- **infra-vm** (`192.168.130.10`, 4 vCPU, 8 GiB, 150 GiB): Caddy, Gitea + PostgreSQL, Gitea Act Runner, Verdaccio, Kellnr, Zot.
- **apps-vm** (`192.168.130.20`, 6 vCPU, 12 GiB, 80 GiB): single-node k3s with stock Traefik, Docker Compose for `nadom` and `notebook`, `cloudflared`.

`nadom`, `notebook`, and some staging apps are public through Cloudflare Tunnel. Everything else is reachable only from the host.

## Invariants

1. **`melnykov` is never touched.** The Ubuntu desktop guest `melnykov` is a separate libvirt domain and is out of scope. No play may define, undefine, start, stop, edit, or autostart it, or touch its disk `/var/lib/libvirt/images/melnykov.qcow2`. Plays act only on domains `infra-vm` and `apps-vm`, network `lab`, pool `lab-images`, and directory `/var/lib/libvirt/images/lab`. They do not touch network `default` and do not restart libvirt daemons. The guard is in [spec/host.md](spec/host.md#melnykov-guard).
2. **One run.** On a Fedora host with `ansible-core`, one command brings the lab from nothing to a green verify:
   `ansible-playbook playbooks/site.yml -K --ask-vault-pass`. A person runs nothing else: no shell script, no file copied to a guest by hand.
3. **Safe to repeat.** A second run of `site.yml` changes nothing, rotates no password or token, and stops nothing on the host.
4. **Minikube stays.** Minikube, mise, Tilt, and `ctlptl-registry` on port 5050 are not changed. Host Docker keeps working.
5. **The lab cannot reach the home LAN.** Guests reach the internet and each other on the ports listed in [spec/network-security.md](spec/network-security.md), and nothing else.

## Acceptance

`playbooks/verify.yml` is the last play of `site.yml` and the only acceptance seam. It checks behavior visible from the host and fails closed.

- The six lab names resolve to the guest addresses.
- HTTPS answers from Gitea, Verdaccio, Kellnr (`/api/v1/health`), and Zot (`/v2/`) with the mkcert CA.
- The apps-vm node is `Ready`.
- Every service of each deployed Compose project is running. A project whose images are not in Gitea Packages yet is reported as `not deployed` and does not fail verify.
- `r2:lab-backup/lab/apps` holds an object at most two days old. This check is skipped while no Compose project is deployed.
- Domain `melnykov` has the same state and the same XML as before the run.
- From apps-vm: no route to the home LAN, none to the host beyond DNS and DHCP, and `npm.lab.local` and `cargo.lab.local` refuse the request.

After the infra play, with no further step:

- On the host, `git`, `pnpm`, `cargo`, `docker`, and `helm` talk to the lab without a second login.
- The Act Runner is registered to organization `lab`, and the organization secrets exist.
- apps-vm pulls OCI images from Zot and Gitea Packages. It has no npm or Cargo client config.

verify does not assert image tags, Caddyfile contents, or SQL schema.

## Accepted risks

- **infra-vm has no backup.** Losing its disk loses Gitea Packages images and charts, private npm packages, crates, and Actions secrets. Git history is on GitHub. The play and CI rebuild the rest.
- **k3s on apps-vm has no backup.** It holds staging data and prod data of test apps only.
- **Public Compose apps share apps-vm with k3s.** `nadom` is OpenCart 2.3 on PHP 7.4. A third guest is deferred to the move to another machine. The firewall rules in [spec/network-security.md](spec/network-security.md) limit what a compromised app reaches.
- **Cloudflare is configured by hand, once.** Tunnel hostnames, Access policies, and R2 lifecycle are dashboard settings. No Cloudflare API token exists in the lab.
- **Host dirt that remains on purpose:** libvirt, the `/etc/hosts` lab block, the mkcert trust store, the FORWARD helper.

## Out of scope

- `melnykov`, in any form.
- Changes to Minikube, mise, Tilt, or `ctlptl-registry` on port 5050.
- Moving the lab to other hardware. Variables for the subnet, addresses, or domain.
- Backup of infra-vm and of k3s. Automatic restore from R2.
- A third guest for public apps.
- Cloudflare API calls from Ansible or from CI.
- Sonatype Nexus. Terraform, OpenTofu, Pulumi.
- A script a person must run. An Ansible task whose only action is a raw `virsh` command.
- Cloudflare Tunnel for `*.lab.local`, Gitea, the registries, the k3s API, sslip.io names, or admin, docs, sandbox, and dbgate.
- A per-app Ansible role, a GitHub Actions runner, a second runner on apps-vm.
- Replacing the two Compose apps with charts. Publishing images or charts to Zot.
- Restoring host k3s state into the guest. The apps-vm cluster is greenfield.
- Deleting deprecated host scripts.

## Phases

Before non-trivial config in a phase, follow [spec/context7.md](spec/context7.md).

[spec/gaps.md](spec/gaps.md) lists every known difference between the code and this spec. The change that fixes a gap deletes its row in the same commit. A phase is `done` only when no row with its number remains. A difference found later becomes a new row before it is fixed.

| Phase | Work | State |
| --- | --- | --- |
| 1 | Host play `host/libvirt.yml`: NAT network, static leases, image pool, FORWARD | done |
| 2 | Same play defines both Debian 12 guests through cloud-init | done |
| 3 | mkcert certificates and `/etc/hosts` on the host; guest plays copy them | done |
| 4 | infra-vm: PostgreSQL + Gitea, Caddy, Verdaccio, Kellnr, Zot, Act Runner | done |
| 5 | apps-vm: k3s, `registries.yaml`, Traefik default certificate, Compose apps | done |
| 6 | `lab-ci` ServiceAccount, app namespaces, CNPG operator, runner kubeconfig | done |
| 7 | rclone timer on both guests | done, replaced by phase 13 |
| 8 | `lab/verify.sh` | done, replaced by phase 16 |
| 9 | `cloudflared` on apps-vm in token mode | done; dashboard move is manual |
| 10 | `host/cutover.yml`: stop host `k3s`, `docker-registry`, `docker-registry-ui`, `master-nadom.service`, `notebook.service`; mark `27_k3s.sh`, `28_registry.sh`, and the hostkit home-cluster path deprecated in the README. Run by hand, after phase 9 serves both public names. Not part of `site.yml`. | open |
| 11 | `playbooks/site.yml` imports libvirt → up → mkcert → infra → apps → verify. `melnykov` guard and the `guests.tsv` preflight. | done |
| 12 | `ansible-vault` file for the tunnel token and R2 keys. Remove every read of `~/.local/share/lab/rebuild-secrets`, including the env caches and `app-images.tar`. Compose projects start only when their images exist. | done |
| 13 | Backup only on apps-vm: `pg_dump` of notebook, `mariadb-dump` of nadom, tar of volume `nadom-image`. Remove the role from infra-vm, the k3s artifacts, `awscli`, and the lifecycle task. | open |
| 14 | Host firewall: lab cannot reach the home LAN or the host. apps-vm nftables. Caddy refuses apps-vm on npm and cargo. | open |
| 15 | NetworkPolicy per app namespace. `unattended-upgrades` on both guests. | open |
| 16 | `playbooks/verify.yml` replaces `verify.sh`. Delete `checks/*.sh`. `ansible.posix.firewalld` replaces the `firewall-cmd` shell task. | open |
| 17 | README: one command, vault, the new backup scope. | open |
