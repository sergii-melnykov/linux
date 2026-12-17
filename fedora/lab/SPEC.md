# Lab VMs: infra + apps

A test lab for local development and for learning Ansible: three KVM guests on the Fedora 44 host (Alienware). This file holds the goal, the invariants, and the open work. Details live in `spec/`.

| File | Holds |
| --- | --- |
| [spec/overview.md](spec/overview.md) | Diagrams: topology, the single run, push to prod |
| [spec/host.md](spec/host.md) | Git layout, tools, libvirt, names, TLS, the single run, secrets, the `melnykov` guard |
| [spec/network-security.md](spec/network-security.md) | Threat model, host and guest firewall, k3s isolation, public tunnel |
| [spec/registries-auth.md](spec/registries-auth.md) | Gitea, Verdaccio, Kellnr, Zot, users, tokens, host client files |
| [spec/ci-deploy.md](spec/ci-deploy.md) | Act Runner, Compose apps, k3s app deploy, CloudNativePG |
| [spec/context7.md](spec/context7.md) | Which docs to read before writing config |
| [spec/gaps.md](spec/gaps.md) | Where the code does not match the spec yet |

Status: the tree matches this spec except for the rows in [spec/gaps.md](spec/gaps.md). The last `site.yml` run on the three existing guests was green on 2026-12-15. A run from nothing was not done. The plays build a lab from nothing or repeat on a current one; they do not move an older lab forward.

## Problem

The Fedora host runs home k3s (hostkit), a Docker Registry on port 5000, and two Compose apps as systemd units. Those daemons, their data, and their firewall rules sit next to daily development. The lab moves them into guests and adds a private + proxy stack for npm, Cargo, Docker, and Helm.

This configuration is a test bed. A later move to another machine, possibly with a virtual network, gets its own configuration and is not a goal here. Addresses and names stay literal in the files.

## Solution

Three Debian 12 guests under libvirt, NAT network `lab` (`192.168.130.0/24`), static leases, `*.lab.local` names in the host `/etc/hosts`, mkcert TLS.

- **infra-vm** (`192.168.130.10`, 4 vCPU, 8 GiB, 150 GiB): Caddy, Gitea + PostgreSQL, Verdaccio, Kellnr, Zot, and the Squid egress proxy of ci-vm.
- **apps-vm** (`192.168.130.20`, 6 vCPU, 12 GiB, 80 GiB): single-node k3s with stock Traefik, Docker Compose for `nadom` and `notebook`, `cloudflared`.
- **ci-vm** (`192.168.130.30`, 6 vCPU, 8 GiB, 200 GiB): two rootless Gitea Act Runners (`lab-check`, `lab-release`) and rootless BuildKit. It holds no service data.

`nadom`, `notebook`, and some staging apps are public through Cloudflare Tunnel. Everything else is reachable only from the host.

## Invariants

1. **`melnykov` is never touched.** The Ubuntu desktop guest `melnykov` is a separate libvirt domain and is out of scope. No play may define, undefine, start, stop, edit, or autostart it, or touch its disk `/var/lib/libvirt/images/melnykov.qcow2`. Plays act only on domains `infra-vm`, `apps-vm`, and `ci-vm`, network `lab`, pool `lab-images`, and directory `/var/lib/libvirt/images/lab`. They do not touch network `default` and do not restart libvirt daemons. The guard is in [spec/host.md](spec/host.md#melnykov-guard).
2. **One run.** On a Fedora host with `ansible-core`, one command brings the lab from nothing to a green verify:
   `ansible-playbook playbooks/site.yml -K --ask-vault-pass`. Up to that point a person runs nothing else: no shell script, no file copied to a guest by hand. A green verify means the platform is up, not that the apps are deployed: the steps a person does after it are in [After the first run](#after-the-first-run).
3. **Safe to repeat.** A second run of `site.yml` changes nothing, rotates no password or token, and stops nothing on the host.
4. **Minikube stays.** Minikube, mise, and Tilt are not changed. Host Docker keeps working. (The dev registry on port 5050 is gone since: the Minikube node builds the dev images and reaches infra-vm on tcp/443, see `spec/network-security.md`.)
5. **The lab cannot reach the home LAN.** Guests reach the internet and each other on the ports listed in [spec/network-security.md](spec/network-security.md), and nothing else.

## Acceptance

`playbooks/verify.yml` is the last play of `site.yml` and the only acceptance seam. It checks behavior visible from the host and fails closed.

- The six lab names resolve to the guest addresses.
- HTTPS answers from Gitea, Verdaccio, Kellnr (`/api/v1/health`), and Zot (`/v2/`) with the mkcert CA.
- The apps-vm node is `Ready`.
- Every service of each deployed Compose project is running. A project whose images are not in Gitea Packages yet is reported as `not deployed` and does not fail verify.
- Domain `melnykov` has the same state and the same XML as before the run.
- The firewall tables are loaded: `lab_guard` on the host, `lab_infra` on infra-vm, `lab_guest` on apps-vm, `lab_ci` on ci-vm.
- From apps-vm: no route to the home LAN, none to the host beyond DNS and DHCP, and `npm.lab.local` and `cargo.lab.local` refuse the request.
- From a Pod on apps-vm: port 22 of the guest is closed, and every sslip host that carries the host-only Middleware answers 403. The probe route answers the host with 418.
- The public URLs of the deployed Compose projects answer through the tunnel.
- From ci-vm: no route to the home LAN, none to the host beyond DNS and DHCP.
- From user `check` on ci-vm: a direct connection to the internet fails, an allowed host answers through the proxy, a lab address is refused by the proxy, and a host outside the allowlist is refused. The last probe runs only when the proxy enforces the allowlist.
- Runners `ci-vm-check` and `ci-vm-release` are online, and infra-vm runs no runner.
- For each app: ServiceAccounts `ci-staging` and `ci-prod` exist, and `ci-staging` may read secrets in `<app>-staging` but not in `<app>` (checked by impersonation, the token is not read).

After the infra play, with no further step:

- On the host, `git`, `yarn`, `cargo`, `docker`, and `helm` talk to the lab without a second login.
- The organization secrets exist.
- apps-vm pulls OCI images from Zot and Gitea Packages. It has no npm or Cargo client config.

After the ci play: both runners are registered to organization `lab`.

verify does not assert image tags, Caddyfile contents, or SQL schema. No play publishes a test package: the write path of npm, Cargo, and Gitea Packages is first proven by a real publish.

## After the first run

On a lab built from nothing, Gitea holds no code and no image. `site.yml` is green at that point, with both Compose projects reported as `not deployed`. A person then does these steps, in this order. None of them is a play, and a repeated `site.yml` does not undo any of them.

1. **Build the job image from the host.** Every job runs in `git.lab.local/lab/tool-ci-image`, the job that would build it included. Push repository `lab/tool-ci-image` to `git.lab.local`, build its image on the host, and push it with the host `admin` login that the infra play wrote. Later versions are built by CI.
2. **Push the application repositories** to `git.lab.local`: `lab/master-nadom`, `lab/notebook`, and each name in `lab_k3s_apps`.
3. **Build and start the Compose apps.** Start `deploy.yml` of `lab/master-nadom` and of `lab/notebook` through `workflow_dispatch`, with `deploy` true. The run builds the images, and the deploy command on apps-vm writes the sha to `APP_TAG` and starts the project.
4. **Set the app secrets** `<ENV>_INFRA_VALUES` and `<ENV>_SERVICES_VALUES` of each k3s app repository in Gitea, then push to `staging`.
5. **Configure Cloudflare** in the dashboard: the tunnel hostnames and the Access applications in [spec/network-security.md](spec/network-security.md#public-tunnel).
6. **Run `site.yml` again.** verify now checks both Compose projects and their public URLs instead of reporting `not deployed`.

## Accepted risks

- **infra-vm has no backup.** Losing its disk loses Gitea Packages images and charts, private npm packages, crates, and Actions secrets. Git history is on GitHub. The play and CI rebuild the rest.
- **k3s on apps-vm has no backup.** It holds staging data and prod data of test apps only.
- **ci-vm has no backup.** The play rebuilds it; caches start cold.
- **The Compose apps have no backup.** Losing the apps-vm disk loses the MariaDB data and the uploaded images of `nadom` and the Postgres data of `notebook`. The shop is a passive site and its owner does not need a copy. No backup sidecar runs in either project.
- **Push access is secret access.** Anyone who can push to an app repository can write a workflow that reads that repository's secrets, `KUBECONFIG_PROD` included, or that asks for runner `lab-release`. Organization secrets are readable from every `lab` repository, so none of them opens apps-vm. Closed registration and protected `main` and `staging` limit who that is.
- **A build step can poison later images.** Third-party install scripts run inside rootless BuildKit on ci-vm. An escape from that sandbox reaches the shared build cache, not the release runner or its secrets.
- **Public Compose apps share apps-vm with k3s.** `nadom` is OpenCart 2.3 on PHP 7.4. A third guest is deferred to the move to another machine. The firewall rules in [spec/network-security.md](spec/network-security.md) limit what a compromised app reaches.
- **A Pod reaches the Compose ports directly.** Any Pod can open `192.168.130.20:9001` and `:9002` and so skip Cloudflare Access on `/admin` of the shop. The address of the Traefik Pod is not stable, so the firewall cannot name it. Both sites are public and keep their own login.
- **CI is `admin` in its namespace.** A deploy token can delete the `lab-default` NetworkPolicy, leave the host-only Middleware off an Ingress, or create an Ingress for another app's host. Charts create their own policies and Ingresses, so a narrower role would break deploys. This is the same trust as push access.
- **Private packages are readable inside the lab.** Verdaccio and Kellnr serve private npm packages and crates without a login to the host, to host containers, and to any job on ci-vm. `lab-check` jobs hold no token, so a login would stop them.
- **A container on the host is the host.** Host Docker masquerades `docker0` to `192.168.130.1`, so a devcontainer reaches SSH and the k3s API of the guests like the host does.
- **infra-vm services share one Docker network.** A compromised Verdaccio or Kellnr reaches the PostgreSQL port of Gitea and needs its password.
- **The Ansible user is root on every guest.** Passwordless sudo, group `docker`, one SSH key, and `host_key_checking = False` on a network only the host reaches.
- **k3s falls back to `docker.io`.** When Zot is down, containerd pulls from the upstream directly.
- **Verdaccio and Kellnr have no retention.** Verdaccio has no eviction for cached upstream tarballs, and the lab sets none for Kellnr. Their caches grow until someone clears them.
- **App namespaces enforce Pod Security `baseline`, not `restricted`.**
- **The `pull` token reads every image of `lab`.** It is the pull secret of every app namespace.
- **`lab-check` cache volumes are shared.** One repository's check job can poison the yarn or cargo cache of another. Those caches never reach a release image.
- **Pinned software is patched by hand.** `unattended-upgrades` covers Debian only. k3s, Docker CE, BuildKit, the runner, `cloudflared`, and the container images move when someone changes the pin.
- **Old platforms stay until the guests are rebuilt.** Debian 12, its Docker 20.10 and docker-compose 1.29, and PHP 7.4 under OpenCart 2.3.
- **DNS is an open channel.** Guests and jobs resolve through the host, so a job can leak data in DNS queries past the proxy.
- **Cloudflare is configured by hand, once.** Tunnel hostnames and Access policies are dashboard settings. No Cloudflare API token exists in the lab.
- **Host dirt that remains on purpose:** libvirt, the `/etc/hosts` lab block, the mkcert trust store, the FORWARD helper.

## Out of scope

- `melnykov`, in any form.
- Changes to Minikube, mise, or Tilt.
- Moving the lab to other hardware. Variables for the subnet, addresses, or domain.
- Backup of any guest or app, to R2 or anywhere else.
- A third guest for public apps.
- A prod release of `app-skeleton` or `seo-platform`. apps-vm (12 GiB) has no room for a second copy next to staging. Namespaces `app-skeleton` and `seo-platform` and their ServiceAccount `ci-prod` exist because every name in `lab_k3s_apps` gets both, and their memory quota is 256Mi so that a deploy fails at once.
- Cloudflare API calls from Ansible or from CI.
- Sonatype Nexus. Terraform, OpenTofu, Pulumi.
- A script a person must run. An Ansible task whose only action is a raw `virsh` command.
- Cloudflare Tunnel for `*.lab.local`, Gitea, the registries, the k3s API, sslip.io names, or admin, docs, sandbox, and dbgate.
- A per-app Ansible role, a GitHub Actions runner, a second runner on apps-vm.
- Replacing the two Compose apps with charts. Publishing images or charts to Zot.
- Restoring host k3s state into the guest. The apps-vm cluster is greenfield.

## Open work

Before non-trivial config, follow [spec/context7.md](spec/context7.md).

[spec/gaps.md](spec/gaps.md) lists every known difference between the code and this spec. The change that fixes a gap deletes its row in the same change. A difference found later becomes a new row before it is fixed.
