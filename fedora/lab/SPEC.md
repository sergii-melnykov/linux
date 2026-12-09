# Lab VMs: infra + apps

Спецификация изолированного lab на двух KVM-виртуалках поверх Fedora 44 (Alienware). Документ фиксирует решения; установка VM, Compose и cutover — отдельные фазы ниже, не часть этого файла.

Статус: **spec only**. Host k3s, `docker-registry` на `:5000` и cloudflared пока работают как сейчас. Minikube / mise / `ctlptl-registry` на `:5050` не меняются.

## Problem Statement

На хосте Fedora уже крутятся home k3s (через hostkit), локальный Docker Registry на порту 5000 и связанные демоны. Это засоряет систему: сервисы в `/etc`, данные на диске хоста, сертификаты и firewall рядом с ежедневной разработкой. Параллельно нужен нормальный private + proxy стек для npm, Cargo, Docker и Helm, плюс место для однонодового k3s и двух старых Compose-приложений (одно из них PHP).

Дневная разработка на Minikube должна остаться на хосте. Данные lab должны переживать поломку диска гостя: бэкап в Cloudflare R2. Перенос lab на другое железо как цель этой спецификации не стоит.

## Solution

Две гостевые VM Debian 12 под libvirt (NAT, статичные адреса, имена `*.lab.local` в `/etc/hosts` хоста). TLS — сертификаты mkcert с хоста.

**infra-vm** (4 vCPU, 8 GiB RAM, 100 GiB): Caddy, Gitea + PostgreSQL, Gitea Act Runner, Verdaccio, Kellnr, Zot, Gitea Packages.

**apps-vm** (6 vCPU, 12 GiB RAM, 80 GiB): однонодовый k3s с Traefik и Docker Compose для двух Compose-приложений.

Долговечность — `rclone` в Cloudflare R2. Приёмка — один скрипт `lab/verify.sh` с хоста. Host k3s и registry `:5000` выключаются только после зелёного verify.

## User Stories

1. As a developer on this laptop, I want Gitea, registries, and k3s to run inside VMs, so that the Fedora host does not gain new application daemons in `/etc`.
2. As a developer, I want Minikube, mise, and `ctlptl-registry` on port 5050 to stay as they are, so that daily Tilt work does not move.
3. As a developer, I want to open `https://git.lab.local` from the host browser, so that I can use Gitea without remembering a guest IP.
4. As a developer, I want `git.lab.local`, `npm.lab.local`, `cargo.lab.local`, and `zot.lab.local` in the host `/etc/hosts`, so that clients resolve the lab without a home router.
5. As a developer, I want mkcert certificates for those names, so that browsers and package clients trust TLS without a public CA.
6. As a developer, I want to push Git repositories to Gitea, so that source for micro-startups lives in the lab.
7. As a developer, I want Gitea backed by PostgreSQL, so that metadata is in a database I can dump.
8. As a developer, I want a Gitea site admin `admin`, an organization `lab`, and a user `ci` who can publish packages into that organization, so that a person and a pipeline do not share one account. Registration stays closed. If a user named `lab` already exists, the play stops and does not delete that user.
9. As a CI job, I want a Gitea Act Runner on infra-vm with the Docker executor, registered to the organization `lab`, so that workflows run next to Git and not on the apps-vm CPU. A later play does not register the runner again.
10. As a CI job, I want the runner to reach the apps-vm Kubernetes API with a kubeconfig, so that a workflow can deploy into k3s.
11. As a developer, I want to `pnpm publish` / `npm publish` to `https://npm.lab.local`, so that private packages such as `@me1a/ui` stay inside the lab.
12. As a developer, I want Verdaccio to cache public npm tarballs from the upstream registry, so that installs work when the upstream is slow and so that one URL serves both private and proxy.
13. As a developer, I want Verdaccio to publish only for the names listed in git, starting with `admin` and `ci`, so that npm publish is not open to every logged-in user. Reading packages stays anonymous. Verdaccio keeps its own passwords. A Gitea login does not publish to npm. A later line in that list can publish. The play adds missing htpasswd entries and does not delete extra ones. `max_users: -1` keeps self-registration off.
14. As a developer, I want to `cargo publish --registry kellnr` against `cargo.lab.local`, so that private crates stay in the lab.
15. As a developer, I want Kellnr to proxy and cache crates.io (sparse index), so that public crates and private crates share one Cargo service.
16. As a developer, I want `~/.cargo/config.toml` to point crates.io at the Kellnr proxy and to declare a separate registry for publish, so that the client config matches Kellnr’s two modes. The infra play writes the admin token into `~/.cargo/credentials.toml` and does not put that token in `config.toml`. Public crate downloads stay anonymous. Kellnr has a group `lab`. Ansible creates that group once and does not assign crate owners.
17. As a developer, I want to `docker push git.lab.local/org/app:tag`, so that private images land in Gitea Packages.
18. As a developer, I want to `helm push` a chart to `oci://git.lab.local/...`, so that private Helm charts use the same OCI store as images.
19. As a developer, I want Gitea to show the package next to the repository, so that I can see which commit produced an image or chart.
20. As a CI job, I want organization secrets `REGISTRY_TOKEN`, `NPM_TOKEN`, and `CARGO_TOKEN` on `lab`, so that pipelines publish as `ci` and the laptop does not hold those tokens. The play writes each secret once and does not overwrite it.
21. As a cluster, I want k3s on apps-vm to pull `docker.io` and GHCR through Zot, so that base images are cached on infra-vm.
22. As a cluster, I want k3s `registries.yaml` to map the private registry host to Gitea Packages, so that workloads pull private images without using the host registry on port 5000.
23. As a developer, I want Zot to refuse every push, including from its admin user, so that private OCI has a single write path (Gitea Packages).
24. As a developer on the lab network, I want unauthenticated pull from Zot, so that k3s and the host Docker daemon can cache public images without extra tokens. Zot still has an admin user and a group `lab`. The git list for Zot is only `admin`. Zot has no `ci` user.
25. As a developer, I want Caddy on infra-vm to terminate TLS and reverse-proxy Gitea, Verdaccio, Kellnr, and Zot, so that Compose services are not published raw on the guest.
26. As a developer, I want apps-vm k3s Ingress on the built-in Traefik, so that new HTTP apps get hostnames without hostkit ingress-nginx.
27. As a developer, I want hostnames for those Ingresses in `/etc/hosts`, so that I can open them from the laptop.
28. As an operator of a PHP app, I want that app in Docker Compose on apps-vm, so that it runs without a Kubernetes rewrite.
29. As an operator of the second Compose app, I want it in the same Compose project (or a sibling Compose file) on apps-vm, so that both apps share the apps guest and stay out of k3s.
30. As a developer, I want Compose app data on guest volumes, so that container recreation does not delete uploads or databases.
31. As a developer, I want new micro-startup workloads on k3s rather than Compose, so that there is one orchestrator for new work.
32. As an operator, I want a nightly (or timer-driven) backup of PostgreSQL dumps, Gitea data, Verdaccio storage, Kellnr storage, Zot storage, Compose volumes, and k3s snapshots to Cloudflare R2, so that guest disk loss is recoverable.
33. As an operator, I want R2 credentials only on the guests (or in an age-encrypted file), so that plaintext keys do not sit in the Fedora home directory.
34. As an operator, I want object retention on the R2 bucket, so that backups do not grow without a bound.
35. As an operator, I want `lab/verify.sh` on the host to check DNS names, HTTPS endpoints, `kubectl get nodes`, Compose status, and that a backup object is listable in R2, so that one command says whether the lab is acceptable.
36. As an operator, I want verify to judge external behavior only, so that refactors inside containers do not break the acceptance test.
37. As an operator, I want to shut down both VMs with a host Ansible play, so that the laptop is quiet when I leave.
38. As an operator, I want to start both VMs with a host Ansible play, so that bringing the lab back is one step.
39. As an operator, I want static libvirt DHCP leases, so that `/etc/hosts` does not rot after reboot.
40. As an operator, I want Debian 12 on both guests, so that both machines patch the same way.
41. As an operator, I want the apps-vm cluster to be greenfield, so that I do not debug a half-migrated host k3s etcd.
42. As an operator, I want to copy any host data I still care about by hand before cutover, so that nothing important disappears when the old cluster stops.
43. As an operator, I want host `k3s`, `docker-registry`, `docker-registry-ui`, and the host Compose units stopped and disabled only after verify is green and the guest tunnel serves the two public names, so that cutover cannot race a broken lab.
44. As an operator, I want the README to mark `27_k3s.sh`, `28_registry.sh`, and the hostkit home-cluster path as deprecated only at cutover, so that the docs match the machine. `31_cloudflared.sh` stays while the host tunnel still serves other hostnames.
45. As an operator, I want `*.lab.local`, Gitea, and the registries to stay on mkcert over the lab NAT, so that Cloudflare Tunnel is not the way the lab itself is exposed and lab backup stays the R2 API.
46. As an operator, I want `housemaster.od.ua` and `notebook.me1a.fyi` served by `cloudflared` on apps-vm the same way the host serves them today, so that those two public names keep working after the host Compose units stop.
47. As a future implementer, I want each phase to consult Context7 before writing config, so that Compose files and `registries.yaml` follow current docs.
48. As a future implementer, I want Kellnr docs from the upstream project when Context7 has no library, so that flags are not invented.
49. As a future implementer, I want guest configuration applied by Ansible from files in git, so that adding a service does not add a shell script.
50. As a future implementer, I want VM create, start, and stop to be Ansible plays on the Fedora host, so that the libvirt network rule and the Debian image pin stay in one role. Guest plays stay `infra` and `apps`.
51. As a future implementer, I want R2 retention as a bucket lifecycle rule, so that backup expiry is not a custom deletion script.
52. As a developer, I want Docker on the Fedora host to keep working for Minikube, so that the lab VMs do not replace the dev runtime.
53. As a developer, I want the infra play to write the host client files, so that `git`, `pnpm`, `cargo`, `docker`, and `helm` talk to the lab without a second login. One Gitea token for `admin` serves git, docker, and helm. npm and Cargo tokens are their own. Admin UI passwords live in `~/.config/lab/credentials`. CI tokens stay off the laptop. Running the host mkcert play again does not remove those tokens.
54. As an operator, I want disk sizes of 100 GiB (infra) and 80 GiB (apps), so that registry caches and two Compose apps fit without resizing on day one.

## Implementation Decisions

- **Layout in git.** All lab artifacts live under `linux/fedora/lab/`: this spec, `verify.sh`, and one Ansible tree `ansible/`. Plays and roles are grouped by target: `playbooks/host` and `roles/host` for the Fedora machine, `playbooks/infra` and `roles/infra` for infra-vm, `playbooks/apps` and `roles/apps` for apps-vm. `roles/common` holds `tls` and `backup`, which both guests use. `roles_path` searches those four directories, so a play still names a role `gitea` or `libvirt`. Host setup scripts outside this tree stay where they are until Phase 10.
- **Tools.** Use the stock tool that already owns the job. Do not add a custom installer, supervisor, or retention loop. Guest configuration is Ansible (`lab/ansible/`): inventory groups `infra` and `apps`, plays `playbooks/infra/main.yml` and `playbooks/apps/main.yml`. A new service is a file in that play, not a new `.sh`. The Fedora host is a separate inventory group, `hypervisor` (`localhost`). `playbooks/host/libvirt.yml` defines the NAT network, the Debian image, and both guests, and it does not start them. `playbooks/host/up.yml` and `playbooks/host/down.yml` start and shut down the guests. `playbooks/host/mkcert.yml` is mkcert and `/etc/hosts` on that same host. The collection is `community.libvirt` 2.4.0 (`ansible/requirements.yml`). DHCP host changes use `community.libvirt.virt_net` with `command: modify`, which updates a live network. A change to the bridge, gateway, or DHCP range is applied only when no domain uses the network. Inputs stay in `roles/host/libvirt/files/`: `network.xml`, `guests.tsv`, `user-data.yaml.tpl`, and `debian-12-image.txt`. If the qcow2 on disk exists and its SHA-512 differs from the pin, the play fails and does not replace the file. `verify.sh` stays the acceptance check. Backup transport is `rclone`. R2 retention is a bucket lifecycle rule. Terraform, OpenTofu, and Pulumi are out for this lab: one host does not need a state file, and a domain `running` flag would start guests that `down.yml` stopped. Do not shell out to `virsh`. `qemu-img create -b` / `-B qcow2` stays a command task: `virt_volume` clones a pool volume and does not create this backing file.
- **Topology.** Two guests. infra-vm holds source control, CI runner, and registries. apps-vm holds k3s and the two Compose apps. Minikube stays on the host and is not a substitute for apps-vm k3s, and apps-vm k3s is not a substitute for Minikube.
- **Guest OS and size.** Debian 12. infra-vm: 4 vCPU, 8 GiB RAM, 100 GiB disk. apps-vm: 6 vCPU, 12 GiB RAM, 80 GiB disk. Host has about 62 GiB RAM; this budget leaves room for the desktop and Minikube.
- **Virtualization.** KVM/libvirt already present (`virsh`, `qemu-system-x86_64`, libvirt daemon). `virt-manager` and the `libvirt` meta package are not installed today; the host play installs `python3-libvirt`, `python3-lxml`, `python3-pycdlib`, and `qemu-img`. Nested KVM is enabled on the Intel host; k3s inside the guest does not require nested virtualization. `infra-vm` autostarts with the host. `apps-vm` starts only from `playbooks/host/up.yml`. `playbooks/host/down.yml` stops both guests for the session; the next host boot brings only infra-vm back. Re-running `playbooks/host/libvirt.yml` does not start a guest that `playbooks/host/down.yml` stopped.
- **Network.** libvirt NAT. Static DHCP leases for both guests. Host `/etc/hosts` maps `*.lab.local` names to those addresses. No bridge into the home LAN. No SSH local-forward as the primary access path. Host k3s sets the iptables FORWARD policy to DROP. Lab egress is an ACCEPT for `virbr-lab` in that same chain (`allow-forward.sh`). An earlier nftables accept does not override that DROP. The host play installs that script as `/usr/local/sbin/lab-allow-forward.sh`, and a `k3s.service` drop-in runs it after every k3s start. Pod and Service CIDRs are not the lab subnet `192.168.130.0/24`.
- **Names.** `git.lab.local` (Gitea UI and Gitea Packages OCI), `npm.lab.local` (Verdaccio), `cargo.lab.local` (Kellnr), `zot.lab.local` (Zot). `nadom.lab.local` и `notebook.lab.local` указывают на apps-vm `192.168.130.20`. Это Ingress Traefik к портам Compose `192.168.130.20:9002` и `:9001`. Caddy на apps-vm для них нет.
- **TLS.** mkcert on the host (existing `26_mkcert.sh` CA). Certificates cover the lab names. Caddy on infra-vm terminates TLS with those files. Compose backends listen on the guest internal network only. apps-vm Traefik uses the same CA material when Ingress TLS is required. Let’s Encrypt and Cloudflare Tunnel are not the lab TLS path.
- **Registries.** No Nexus. Verdaccio: private npm plus proxy. Kellnr: private Cargo plus crates.io proxy. Gitea Packages: private Docker and OCI Helm. Zot: pull-through cache for Docker Hub and GHCR only.
- **Auth.** Gitea, Verdaccio, and Kellnr each have their own `admin` and `ci` users. Passwords and tokens are generated once on the guest. A later play does not rotate them and does not rewrite Gitea team membership or Kellnr group membership. Gitea registration is closed. `admin` is the site admin and the owner of organization `lab`. `ci` is not a site admin and can publish packages into `lab`. Verdaccio has no organizations: anonymous read, and publish rights are the names in `ansible/group_vars/registry_access.yml`. Kellnr has group `lab`. Public crate downloads stay anonymous. Ansible does not assign crate owners. Zot has user `admin` and group `lab`, anonymous read, and no push for anyone. Private image pulls that need credentials use a Gitea token. Organization `lab` holds Actions secrets `REGISTRY_TOKEN`, `NPM_TOKEN`, and `CARGO_TOKEN`, written once. The infra play writes the laptop's npm, cargo, docker, helm, and git credentials for `admin`, plus `~/.config/lab/credentials`.
- **apps-vm runtimes.** k3s is the runtime for new workloads, with stock Traefik, not hostkit ingress-nginx. Docker Compose exists only for the two Compose applications, one of them PHP. Its daemon mirrors Docker Hub through `https://zot.lab.local`. A GHCR image is referenced as `zot.lab.local/<path>` because dockerd mirrors only Docker Hub. Their data directories are named volumes on the guest disk. Код master-nadom запечён в образы `nadom-php` и `nadom-nginx`; поверх тома `image/`, `system/storage/`, `export/` и данные MariaDB. notebook пересобирает только `next` и `api`.
- **CI.** Act Runner on infra-vm. New workloads deploy to apps-vm by kubeconfig (or SSH if kubeconfig-from-runner is blocked). The runner is not installed on apps-vm. Compose app images are built by `.gitea/workflows/deploy.yml` through `workflow_dispatch`. Input `deploy` defaults to false: the run pushes `git.lab.local/lab/<image>:<git sha>` and does not SSH. SSH `deploy@192.168.130.20` and `docker-compose up -d` run only when `deploy` is true. A push to `main` does not start the workflow. Registry login user is `ci`. The organization secret for that login is `REGISTRY_TOKEN`. `NPM_TOKEN` and `CARGO_TOKEN` are the other organization secrets. `DEPLOY_SSH_KEY` is used only when `deploy` is true. The sha is the `APP_TAG` line in the guest env. Fetch stays on GitHub, and push also writes to `git.lab.local`. Host `master-nadom.service` and `notebook.service` stay until Phase 10. The public Cloudflare tunnel for these two names moves to apps-vm in Phase 9, before that cutover.
- **Data.** Greenfield. Do not restore the current host k3s state into the guest. Anything still needed from the host cluster is copied manually before cutover.
- **Backup.** `rclone` to Cloudflare R2, installed by Ansible as a systemd timer. Minimum set: PostgreSQL dump, Gitea data, Verdaccio storage, Kellnr storage, Zot storage, Compose app volumes, k3s snapshot (SQLite/etcd as shipped by the k3s version) plus persistent volumes that apps cannot rebuild. Retention is an R2 bucket lifecycle rule, not a script that deletes objects. Secrets stay on the guest or in an encrypted file in git.
- **Public tunnel.** Phase 9 runs only after `lab/verify.sh` succeeds. `cloudflared` on apps-vm follows the host pattern for these two apps: a systemd unit, token mode, hostnames managed in the Cloudflare dashboard. Origins stay HTTP on the guest loopback: `housemaster.od.ua` → `http://127.0.0.1:9002`, `notebook.me1a.fyi` → `http://127.0.0.1:9001`. The token file lives only on apps-vm, same rule as `rclone.conf`. Ansible installs the package and the unit. It does not call `hostkit` and it does not store the token in git. Compose also publishes `127.0.0.1:9002` and `127.0.0.1:9001`. The existing `192.168.130.20` publishes stay so Traefik can reach `nadom.lab.local` and `notebook.lab.local`. Do not put `*.lab.local`, Gitea, the registries, or the k3s API on this tunnel. When both public URLs answer from the guest, delete those two hostnames from the host tunnel. Leave the host `cloudflared` unit running when it still serves other names.
- **Cutover gate.** Phase 10 runs only after Phase 9. Then stop and disable host `k3s`, `docker-registry`, `docker-registry-ui`, `master-nadom.service`, and `notebook.service`. Then mark deprecated in the README: `scripts/setup/27_k3s.sh`, `scripts/setup/28_registry.sh`, and the hostkit home-cluster path. Leave `scripts/setup/31_cloudflared.sh` in place while the host tunnel still serves other hostnames. Do not delete those scripts in the cutover change. Do not touch Minikube or port 5050.
- **Host dirt that remains on purpose.** libvirt, `/etc/hosts` lab lines, and the mkcert trust store. Application daemons for Gitea and the registries do not run on the host.

### Execution phases

Phase 0 is this document. Phases 1–10 are later sessions. Before any non-trivial config in a phase, follow [When implementing, use Context7](#when-implementing-use-context7).

| Phase | Work | Context7 before editing |
| --- | --- | --- |
| 0 | This spec and a README pointer. No VMs. | none |
| 1 | Host play `ansible/playbooks/host/libvirt.yml`: NAT network, static leases, qcow2 directory, FORWARD. Power is `playbooks/host/up.yml` and `playbooks/host/down.yml`. | community.libvirt virt_net, libvirt DHCP host |
| 2 | Same host play creates both Debian 12 guests via cloud-init: user, SSH key, hostname, Docker baseline. Sizes from the table above. | cloud-init, community.libvirt virt and virt_volume |
| 3 | mkcert certs for the lab names on the host. The `infra` and `apps` plays copy them onto the guests. Host `/etc/hosts`. | mkcert, Ansible copy |
| 4 | Compose files for infra-vm, applied by the `infra` play, in order: PostgreSQL + Gitea (Packages enabled), Caddy with mkcert files, Verdaccio, Kellnr, Zot, Act Runner. | Gitea, Caddy, Caddy Docker, Verdaccio, Kellnr (upstream if missing), Zot, Gitea Runner, Ansible docker compose — one query per service |
| 5 | `apps` play: k3s, `registries.yaml` (`docker.io` → Zot, private host → Gitea), Traefik Ingress names, Compose for the two Compose apps. | k3s registries, Docker Compose, Ansible |
| 6 | `infra` play installs the runner kubeconfig for apps-vm. Smoke: npm publish, cargo publish, docker/helm push to Gitea, Pod pull through Zot. | Gitea Actions / runner; k3s pull secrets if Packages requires auth |
| 7 | Plays install the rclone remote and a systemd timer for the minimum set. Lifecycle is an R2 bucket setting. | rclone S3/Cloudflare, Cloudflare R2 lifecycle, Ansible systemd |
| 8 | `lab/verify.sh` as the single acceptance seam. | none beyond the tools the script calls |
| 9 | After green verify: `cloudflared` on apps-vm, token mode, systemd. `housemaster.od.ua` → `http://127.0.0.1:9002`, `notebook.me1a.fyi` → `http://127.0.0.1:9001`. Then remove only those two hostnames from the host tunnel. | cloudflared (token service, ingress origin) |
| 10 | After Phase 9: stop host k3s, `:5000` registry units, and the host Compose units; deprecate `27_k3s.sh`, `28_registry.sh`, and the hostkit home-cluster path in the README. | none |

## Testing Decisions

A good test checks behavior visible from the Fedora host: names resolve, HTTPS responds, the cluster node is Ready, the Compose project is up, and a backup object can be listed in R2. It does not assert container image tags, Caddyfile internals, or SQL schema.

- **Module under test.** The lab as one system, through `lab/verify.sh` (Phase 8). That is the only acceptance seam for v1.
- **What verify covers.** DNS records for the lab names; HTTPS to Gitea, Verdaccio, Kellnr, and Zot; `kubectl get nodes` against apps-vm; Compose process status for the Compose apps; `rclone` list of the backup prefix after a real or dry-run backup that actually writes an object.
- **What v1 does not cover.** Unit tests inside containers, restore drills beyond a documented manual restore, performance, and multi-node k3s.
- **Prior art.** Idempotent host scripts under `linux/fedora/scripts/dev/` (`cluster:ensure`, `cluster:status`). verify should be safe to re-run and should fail closed when a check fails.

## Out of Scope

- Changes to Minikube, mise, Tilt, or `ctlptl-registry` on port 5050.
- Sonatype Nexus.
- Cloudflare Tunnel for `*.lab.local`, Gitea, the registries, or the k3s API. The two public Compose hostnames are Phase 9. R2 backup stays in scope.
- Live migration of the current host k3s datastore into apps-vm.
- Treating a qcow2 copy as the migration plan to another physical server.
- Replacing the two Compose apps with Kubernetes charts.
- Deleting deprecated host scripts.
- Publishing images or charts to Zot.
- A second CI runner on apps-vm.
- Terraform, OpenTofu, or Pulumi for this lab.
- A new shell script per lab service. An Ansible task whose only action is a raw `virsh` command.
- Issue-tracker publication. There is no `ready-for-agent` label vocabulary in this repo yet. Run `/setup-matt-pocock-skills` before moving this spec to a tracker.

## Further Notes

### Compose apps

- Образы: `git.lab.local/lab/nadom-php`, `nadom-nginx`, `notebook-next`, `notebook-api`. Плавающий `latest` на гостя не выкатывается.
- Каталоги гостя: `/etc/lab/nadom`, `/etc/lab/notebook`. Env создаётся Ansible только если файла ещё нет. Пароли в git не лежат.
- `SITE_URL` гостя для магазина — `https://nadom.lab.local/`. Живые тома хоста не копируются. Дамп MariaDB берётся из `docker/db-init`, если файл уже есть. Postgres notebook стартует пустым.
- Хостовые `docker-compose.pub.yml`, `master-nadom.service` и `notebook.service` остаются до Phase 10. Phase 9 переносит туннель `housemaster.od.ua` / `notebook.me1a.fyi` на apps-vm.

### Host facts at spec time

- RAM: about 62.5 GiB total, with tens of GiB available when the spec was written.
- `virsh` and `qemu-system-x86_64` are installed. `virt-manager` is not.
- `docker` and host `k3s` were active. Minikube was not running as a systemd unit.
- Nested KVM (`kvm_intel`) is on. That fact is recorded so nobody “fixes” it for this design; the guest k3s does not need it.

### Critique kept in the design

- The host is not empty. libvirt, hosts entries, and the mkcert CA stay. The win is the absence of Gitea, registries, and home k3s as host services.
- Two VMs cost two OS patch cycles and a network path between guests. That cost was accepted so infra can stay up while apps-vm is off, and so k3s does not share a failure domain with Gitea.
- Split registries (Verdaccio, Kellnr, Gitea Packages, Zot) were chosen over Nexus to avoid Community Edition limits and to keep private OCI next to Git.
- Backup to R2 replaced “copy the qcow2 to the next server” as the durability story.
- Guest config is Ansible plus the upstream file for each service (Compose, Caddyfile, `registries.yaml`, systemd timer). The host hypervisor is Ansible too, in a separate play aimed at `localhost`, using `community.libvirt` rather than `virsh`. Terraform stays rejected: a `running` flag in that state fights `down.yml`. The define play does not set `state: running`.

### When implementing, use Context7

Future implementation sessions must call Context7 before writing non-trivial configuration. Do not trust training-data flags for these products.

1. Call `resolve-library-id` with the library name and a query for the single concept you are about to configure.
2. Call `query-docs` once per concept. Do not ask for the whole stack in one query.
3. In the session summary, name the `libraryId` and the behavior you took from the docs.
4. If resolve returns no real match, read the upstream docs and pin a version. Do not invent flags. Kellnr was in this state when the spec was written.

| Component | Resolve as | Preferred library ID if still valid | Typical query |
| --- | --- | --- | --- |
| Caddy reverse proxy and file TLS | Caddy, Caddyfile | `/websites/caddyserver_caddyfile`, `/caddyserver/website` | file certificates, reverse_proxy |
| Caddy in Docker | Caddy Docker | `/caddyserver/caddy-docker` | mount Caddyfile and certs |
| Gitea and Packages | Gitea | `/websites/gitea` or `/go-gitea/gitea` | enable Docker and Helm packages, app.ini |
| Act Runner | Gitea Runner | `/git_gitea_com/gitea_runner` | Docker executor, registration token |
| Verdaccio | Verdaccio | `/websites/verdaccio` or `/verdaccio/verdaccio` | uplinks, publish, auth plugin |
| Kellnr | Kellnr | resolve at implementation time | sparse index, crates.io proxy, publish |
| Zot | Zot | `/project-zot/zot` | pull-through mirror, config |
| k3s | K3s | `/k3s-io/docs` | registries.yaml, private registry, Traefik |
| rclone to R2 | Rclone, Cloudflare R2 | `/rclone/rclone` plus a Cloudflare R2 resolve | S3 provider Cloudflare, lifecycle |
| Docker Compose | Docker Compose | resolve at implementation time | volumes, healthcheck |
| libvirt on the Fedora host | community.libvirt 2.4.0 | docs.ansible.com (Context7 has no collection index) | virt_net modify, virt define, virt_volume create_cidata_cdrom |
| mkcert | mkcert | resolve at implementation time | CAROOT, multi-SAN certificate |
| Ansible plays | Ansible | resolve at implementation time | copy, docker compose v2, systemd timer |
| cloudflared on apps-vm | cloudflared | resolve at implementation time | token service install, HTTP origin to localhost |

Preferred IDs were resolved while writing this spec. Re-resolve at implementation time if a call fails or the docs look stale.
