# Lab VMs: infra + apps

A test lab for local development and for learning Ansible: three KVM guests on the Fedora 44 host (Alienware). This file holds the goal, the invariants, and the work list. Details live in `spec/`.

| File | Holds |
| --- | --- |
| [spec/host.md](spec/host.md) | Git layout, tools, libvirt, names, TLS, the single run, secrets, the `melnykov` guard |
| [spec/network-security.md](spec/network-security.md) | Threat model, host and guest firewall, k3s isolation, public tunnel |
| [spec/registries-auth.md](spec/registries-auth.md) | Gitea, Verdaccio, Kellnr, Zot, users, tokens, host client files |
| [spec/ci-deploy.md](spec/ci-deploy.md) | Act Runner, Compose apps, k3s app deploy, CloudNativePG |
| [spec/backup.md](spec/backup.md) | What goes to R2, what is not backed up, manual restore |
| [spec/context7.md](spec/context7.md) | Which docs to read before writing config |
| [spec/gaps.md](spec/gaps.md) | Where the code does not match the spec yet |

Status: phases 1–20 are in the tree. A `site.yml` run on the three existing guests was green on 2026-12-14; a run from nothing was not done. Phase 10 (host cutover) was done on 2026-12-13 and 2026-12-14: services removed by hand, host scripts, hostkit, and registry data deleted. Phase 21 was cut over on 2026-12-14: the new workflows deployed nadom and notebook and are merged in the Compose and tool repositories; their merge in `app-skeleton` and `parsing-platform` is open (gap 24). Phase 22 is done (2026-12-14). Phase 23 is done (2026-12-14). Phase 25 is done except the notebook sidecar. Open work: gaps 24 and 32 in [spec/gaps.md](spec/gaps.md).

## Problem

The Fedora host runs home k3s (hostkit), a Docker Registry on port 5000, and two Compose apps as systemd units. Those daemons, their data, and their firewall rules sit next to daily development. The lab moves them into two guests and adds a private + proxy stack for npm, Cargo, Docker, and Helm.

This configuration is a test bed. A later move to another machine, possibly with a virtual network, gets its own configuration and is not a goal here. Addresses and names stay literal in the files.

## Solution

Three Debian 12 guests under libvirt, NAT network `lab` (`192.168.130.0/24`), static leases, `*.lab.local` names in the host `/etc/hosts`, mkcert TLS.

- **infra-vm** (`192.168.130.10`, 4 vCPU, 8 GiB, 150 GiB): Caddy, Gitea + PostgreSQL, Gitea Act Runner, Verdaccio, Kellnr, Zot.
- **apps-vm** (`192.168.130.20`, 6 vCPU, 12 GiB, 80 GiB): single-node k3s with stock Traefik, Docker Compose for `nadom` and `notebook`, `cloudflared`.
- **ci-vm** (`192.168.130.30`, 6 vCPU, 8 GiB, 40 GiB): two rootless Gitea Act Runners (`lab-check`, `lab-release`) and rootless BuildKit. It holds no service data.

`nadom`, `notebook`, and some staging apps are public through Cloudflare Tunnel. Everything else is reachable only from the host.

## Invariants

1. **`melnykov` is never touched.** The Ubuntu desktop guest `melnykov` is a separate libvirt domain and is out of scope. No play may define, undefine, start, stop, edit, or autostart it, or touch its disk `/var/lib/libvirt/images/melnykov.qcow2`. Plays act only on domains `infra-vm`, `apps-vm`, and `ci-vm`, network `lab`, pool `lab-images`, and directory `/var/lib/libvirt/images/lab`. They do not touch network `default` and do not restart libvirt daemons. The guard is in [spec/host.md](spec/host.md#melnykov-guard).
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
- From ci-vm: no route to the home LAN, none to the host beyond DNS and DHCP.
- Runners `ci-vm-check` and `ci-vm-release` are online, and infra-vm runs no runner.
- For each app: ServiceAccounts `ci-staging` and `ci-prod` exist, and `ci-staging` may read secrets in `<app>-staging` but not in `<app>` (checked by impersonation, the token is not read).

After the infra play, with no further step:

- On the host, `git`, `pnpm`, `cargo`, `docker`, and `helm` talk to the lab without a second login.
- The organization secrets exist.
- apps-vm pulls OCI images from Zot and Gitea Packages. It has no npm or Cargo client config.

After the ci play: both runners are registered to organization `lab`.

verify does not assert image tags, Caddyfile contents, or SQL schema.

## Accepted risks

- **infra-vm has no backup.** Losing its disk loses Gitea Packages images and charts, private npm packages, crates, and Actions secrets. Git history is on GitHub. The play and CI rebuild the rest.
- **k3s on apps-vm has no backup.** It holds staging data and prod data of test apps only.
- **ci-vm has no backup.** The play rebuilds it; caches start cold.
- **Push access is secret access.** Anyone who can push to an app repository can write a workflow that reads that repository's secrets, `KUBECONFIG_PROD` included, or that asks for runner `lab-release`. Organization secrets are readable from every `lab` repository, so none of them opens apps-vm. Closed registration and protected `main` and `staging` limit who that is.
- **A build step can poison later images.** Third-party install scripts run inside rootless BuildKit on ci-vm. An escape from that sandbox reaches the shared build cache, not the release runner or its secrets.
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
| 10 | Stop host `k3s`, `docker-registry`, `docker-registry-ui`, `master-nadom.service`, `notebook.service`. Delete `25_qdrant.sh`, `27_k3s.sh`, `28_registry.sh`, `30_hostkit.sh`, `31_cloudflared.sh`, and `lib/hostkit`. | done 2026-12-14; services removed by hand, no `cutover.yml` |
| 11 | `playbooks/site.yml` imports libvirt → up → mkcert → infra → ci → apps → verify. `melnykov` guard and the `guests.tsv` preflight. | done |
| 12 | `ansible-vault` file for the tunnel token and R2 keys. Remove every read of `~/.local/share/lab/rebuild-secrets`, including the env caches and `app-images.tar`. Compose projects start only when their images exist. | done |
| 13 | Backup only on apps-vm: `pg_dump` of notebook, `mariadb-dump` of nadom, tar of volume `nadom-image`. Remove the role from infra-vm, the k3s artifacts, `awscli`, and the lifecycle task. | done |
| 14 | Host firewall: lab cannot reach the home LAN or the host. apps-vm nftables. Caddy refuses apps-vm on npm and cargo. | done |
| 15 | NetworkPolicy per app namespace. `unattended-upgrades` on both guests. | done |
| 16 | `playbooks/verify.yml` replaces `verify.sh`. Delete `checks/*.sh`. `ansible.posix.firewalld` replaces the `firewall-cmd` shell task. | done |
| 17 | README: one command, vault, the new backup scope. | done |
| 18 | Spec: ci-vm with two runners, CI split into check, staging, and prod, two ServiceAccounts per app, Gitea user `pull`. | done |
| 19 | `host/libvirt.yml` defines ci-vm. Caddy lets ci-vm reach npm and cargo. apps-vm also accepts 22 and 6443 from ci-vm. | done |
| 20 | `ci/main.yml`: ci-vm nftables, rootless BuildKit, and two rootless Act Runners on ci-vm, next to the old runner. | done |
| 21 | `ci-staging` and `ci-prod` per app, repository secrets `KUBECONFIG_STAGING` and `KUBECONFIG_PROD`, Gitea user `pull` and its pull secret (k3s and Compose), `lab-ci` removed, `REGISTRY_TOKEN` rotated once. `DEPLOY_SSH_KEY` becomes a repository secret behind a forced command. Missing app repositories are created. Secrets follow the fingerprint rule. Workflows of every `lab` repository move to the two runner labels. Then the runner leaves infra-vm, and apps-vm stops accepting 22 and 6443 from infra-vm. One cutover: deploys need both the new secrets and the new runners. | done 2026-12-14; workflows on branches `lab/phase-21-*`, merge into default branches open (gap 24) |
| 22 | Gitea: protected `main` and `staging` in app repositories, package cleanup rule. | done 2026-12-14; organization `lab` made private in the same phase (gap 35) |
| 23 | `verify.yml` checks phases 19–22. | done 2026-12-14 |
| 24 | One live `site.yml` run of the tree as it is, on the three guests, to a green verify. Each failure becomes a gap row before it is fixed. Done before phase 21: that cutover is one-way. | done 2026-12-14 as a repeat run on existing guests; a build from nothing was not done |
| 25 | Hardening from the 2026-12-14 audit: own certificate for apps-vm, Zot prefix per upstream, notebook sidecar and Adminer removed, Compose config files in the lab tree, containers closed off from Pods and guest ports. Zot user `pull` (read only) is the Docker login on apps-vm. | done 2026-12-14, except the notebook sidecar: it stays until R2 backups are on (gap 32) |
