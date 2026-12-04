# Lab VMs: infra + apps

Спецификация изолированного lab на двух KVM-виртуалках поверх Fedora 44 (Alienware). Документ фиксирует решения; установка VM, Compose и cutover — отдельные фазы ниже, не часть этого файла.

Статус: **spec only**. Host k3s, `docker-registry` на `:5000` и cloudflared пока работают как сейчас. Minikube / mise / `ctlptl-registry` на `:5050` не меняются.

## Problem Statement

На хосте Fedora уже крутятся home k3s (через hostkit), локальный Docker Registry на порту 5000 и связанные демоны. Это засоряет систему: сервисы в `/etc`, данные на диске хоста, сертификаты и firewall рядом с ежедневной разработкой. Параллельно нужен нормальный private + proxy стек для npm, Cargo, Docker и Helm, плюс место для однонодового k3s и двух старых Compose-приложений (одно из них PHP).

Дневная разработка на Minikube должна остаться на хосте. Данные lab должны переживать поломку диска гостя: бэкап в Cloudflare R2. Перенос lab на другое железо как цель этой спецификации не стоит.

## Solution

Две гостевые VM Debian 12 под libvirt (NAT, статичные адреса, имена `*.lab.local` в `/etc/hosts` хоста). TLS — сертификаты mkcert с хоста.

**infra-vm** (4 vCPU, 8 GiB RAM, 100 GiB): Caddy, Gitea + PostgreSQL, Gitea Act Runner, Verdaccio, Kellnr, Zot, Gitea Packages.

**apps-vm** (6 vCPU, 12 GiB RAM, 80 GiB): однонодовый k3s с Traefik и Docker Compose для двух legacy-приложений.

Долговечность — `rclone` в Cloudflare R2. Приёмка — один скрипт `lab/verify.sh` с хоста. Host k3s и registry `:5000` выключаются только после зелёного verify.

## User Stories

1. As a developer on this laptop, I want Gitea, registries, and k3s to run inside VMs, so that the Fedora host does not gain new application daemons in `/etc`.
2. As a developer, I want Minikube, mise, and `ctlptl-registry` on port 5050 to stay as they are, so that daily Tilt work does not move.
3. As a developer, I want to open `https://git.lab.local` from the host browser, so that I can use Gitea without remembering a guest IP.
4. As a developer, I want `git.lab.local`, `npm.lab.local`, `cargo.lab.local`, and `zot.lab.local` in the host `/etc/hosts`, so that clients resolve the lab without a home router.
5. As a developer, I want mkcert certificates for those names, so that browsers and package clients trust TLS without a public CA.
6. As a developer, I want to push Git repositories to Gitea, so that source for micro-startups lives in the lab.
7. As a developer, I want Gitea backed by PostgreSQL, so that metadata is in a database I can dump.
8. As a developer, I want Gitea user accounts and personal access tokens, so that publish rights have one identity source.
9. As a CI job, I want a Gitea Act Runner on infra-vm with the Docker executor, so that workflows run next to Git and not on the apps-vm CPU.
10. As a CI job, I want the runner to reach the apps-vm Kubernetes API with a kubeconfig, so that a workflow can deploy into k3s.
11. As a developer, I want to `pnpm publish` / `npm publish` to `https://npm.lab.local`, so that private packages such as `@me1a/ui` stay inside the lab.
12. As a developer, I want Verdaccio to cache public npm tarballs from the upstream registry, so that installs work when the upstream is slow and so that one URL serves both private and proxy.
13. As a developer, I want Verdaccio publish auth tied to Gitea credentials, so that I do not keep a second password list.
14. As a developer, I want to `cargo publish --registry kellnr` against `cargo.lab.local`, so that private crates stay in the lab.
15. As a developer, I want Kellnr to proxy and cache crates.io (sparse index), so that public crates and private crates share one Cargo service.
16. As a developer, I want `~/.cargo/config.toml` to point crates.io at the Kellnr proxy and to declare a separate registry for publish, so that the client config matches Kellnr’s two modes.
17. As a developer, I want to `docker push git.lab.local/org/app:tag`, so that private images land in Gitea Packages.
18. As a developer, I want to `helm push` a chart to `oci://git.lab.local/...`, so that private Helm charts use the same OCI store as images.
19. As a developer, I want Gitea to show the package next to the repository, so that I can see which commit produced an image or chart.
20. As a developer, I want pipeline tokens to push to Gitea Packages, so that CI does not need a second registry login.
21. As a cluster, I want k3s on apps-vm to pull `docker.io` and GHCR through Zot, so that base images are cached on infra-vm.
22. As a cluster, I want k3s `registries.yaml` to map the private registry host to Gitea Packages, so that workloads pull private images without using the host registry on port 5000.
23. As a developer, I want Zot to refuse being the publish target, so that private OCI has a single write path (Gitea Packages).
24. As a developer on the lab network, I want unauthenticated pull from Zot, so that k3s and the host Docker daemon can cache public images without extra tokens.
25. As a developer, I want Caddy on infra-vm to terminate TLS and reverse-proxy Gitea, Verdaccio, Kellnr, and Zot, so that Compose services are not published raw on the guest.
26. As a developer, I want apps-vm k3s Ingress on the built-in Traefik, so that new HTTP apps get hostnames without hostkit ingress-nginx.
27. As a developer, I want hostnames for those Ingresses in `/etc/hosts`, so that I can open them from the laptop.
28. As an operator of a legacy PHP app, I want that app in Docker Compose on apps-vm, so that it runs without a Kubernetes rewrite.
29. As an operator of the second legacy app, I want it in the same Compose project (or a sibling Compose file) on apps-vm, so that both old apps share the apps guest and stay out of k3s.
30. As a developer, I want Compose app data on guest volumes, so that container recreation does not delete uploads or databases.
31. As a developer, I want new micro-startup workloads on k3s rather than Compose, so that there is one orchestrator for new work.
32. As an operator, I want a nightly (or timer-driven) backup of PostgreSQL dumps, Gitea data, Verdaccio storage, Kellnr storage, Zot storage, Compose volumes, and k3s snapshots to Cloudflare R2, so that guest disk loss is recoverable.
33. As an operator, I want R2 credentials only on the guests (or in an age-encrypted file), so that plaintext keys do not sit in the Fedora home directory.
34. As an operator, I want object retention on the R2 bucket, so that backups do not grow without a bound.
35. As an operator, I want `lab/verify.sh` on the host to check DNS names, HTTPS endpoints, `kubectl get nodes`, Compose status, and that a backup object is listable in R2, so that one command says whether the lab is acceptable.
36. As an operator, I want verify to judge external behavior only, so that refactors inside containers do not break the acceptance test.
37. As an operator, I want to shut down both VMs with a host script (`virsh shutdown`), so that the laptop is quiet when I leave.
38. As an operator, I want to start both VMs with a host script, so that bringing the lab back is one step.
39. As an operator, I want static libvirt DHCP leases, so that `/etc/hosts` does not rot after reboot.
40. As an operator, I want Debian 12 on both guests, so that both machines patch the same way.
41. As an operator, I want the apps-vm cluster to be greenfield, so that I do not debug a half-migrated host k3s etcd.
42. As an operator, I want to copy any host data I still care about by hand before cutover, so that nothing important disappears when the old cluster stops.
43. As an operator, I want host `k3s`, `docker-registry`, and `docker-registry-ui` stopped and disabled only after verify is green, so that cutover cannot race a broken lab.
44. As an operator, I want the README to mark `27_k3s.sh`, `28_registry.sh`, `31_cloudflared.sh`, and the hostkit home-cluster path as deprecated only at cutover, so that the docs match the machine.
45. As an operator, I want cloudflared to stop being the way this lab is exposed, so that lab TLS stays mkcert and lab backup stays the R2 API.
46. As a future implementer, I want each phase to consult Context7 before writing config, so that Compose files and `registries.yaml` follow current docs.
47. As a future implementer, I want Kellnr docs from the upstream project when Context7 has no library, so that flags are not invented.
48. As a future implementer, I want guest configuration applied by Ansible from files in git, so that adding a service does not add a shell script.
49. As a future implementer, I want VM create, start, and stop to stay the existing libvirt scripts, so that the libvirt 12 network rule and the Debian image pin stay in one place.
50. As a future implementer, I want R2 retention as a bucket lifecycle rule, so that backup expiry is not a custom deletion script.
51. As a developer, I want Docker on the Fedora host to keep working for Minikube, so that the lab VMs do not replace the dev runtime.
52. As a developer, I want package clients on the host (`git`, `pnpm`, `cargo`, `docker`, `helm`) to talk to the lab over the NAT network, so that I do not SSH-tunnel every command.
53. As an operator, I want disk sizes of 100 GiB (infra) and 80 GiB (apps), so that registry caches and two legacy apps fit without resizing on day one.

## Implementation Decisions

- **Layout in git.** All lab artifacts live under `linux/fedora/lab/`: this spec, libvirt/cloud-init assets, `ansible/` (plays plus the Compose files, Caddyfile, `registries.yaml`, and unit files they install), and `verify.sh`. Host setup scripts stay where they are until Phase 9.
- **Tools.** Use the stock tool that already owns the job. Do not add a custom installer, supervisor, or retention loop. Guest configuration is Ansible (`lab/ansible/`): an inventory of the two guests and plays `infra` and `apps`. A new service is a file in that play, not a new `.sh`. Host libvirt stays `ensure-net.sh`, `ensure-vms.sh`, `vm-up.sh`, and `vm-down.sh`. Those scripts own the libvirt 12 rule (do not redefine the network while a domain uses it) and the Debian image pin. `verify.sh` stays the acceptance check. Backup transport is `rclone`. R2 retention is a bucket lifecycle rule. Terraform, OpenTofu, and Pulumi are out for this lab: one host does not need a state file, and a domain `running` flag would start guests that `vm-down.sh` stopped. Do not reimplement the host scripts as Ansible tasks that shell out to `virsh`.
- **Topology.** Two guests. infra-vm holds source control, CI runner, and registries. apps-vm holds k3s and the two legacy Compose apps. Minikube stays on the host and is not a substitute for apps-vm k3s, and apps-vm k3s is not a substitute for Minikube.
- **Guest OS and size.** Debian 12. infra-vm: 4 vCPU, 8 GiB RAM, 100 GiB disk. apps-vm: 6 vCPU, 12 GiB RAM, 80 GiB disk. Host has about 62 GiB RAM; this budget leaves room for the desktop and Minikube.
- **Virtualization.** KVM/libvirt already present (`virsh`, `qemu-system-x86_64`, libvirt daemon). `virt-manager` and the `libvirt` meta package are not installed today; Phase 1 may add them. Nested KVM is enabled on the Intel host; k3s inside the guest does not require nested virtualization.
- **Network.** libvirt NAT. Static DHCP leases for both guests. Host `/etc/hosts` maps `*.lab.local` names to those addresses. No bridge into the home LAN. No SSH local-forward as the primary access path.
- **Names.** `git.lab.local` (Gitea UI and Gitea Packages OCI), `npm.lab.local` (Verdaccio), `cargo.lab.local` (Kellnr), `zot.lab.local` (Zot). Two Compose apps and k3s Ingress hosts get their own `*.lab.local` names when those apps are wired; record the concrete names in this spec’s follow-up note or in the Compose/Ingress manifests under `lab/` when they exist. Do not leave them only in someone’s shell history.
- **TLS.** mkcert on the host (existing `26_mkcert.sh` CA). Certificates cover the lab names. Caddy on infra-vm terminates TLS with those files. Compose backends listen on the guest internal network only. apps-vm Traefik uses the same CA material when Ingress TLS is required. Let’s Encrypt and Cloudflare Tunnel are not the lab TLS path.
- **Registries.** No Nexus. Verdaccio: private npm plus proxy. Kellnr: private Cargo plus crates.io proxy. Gitea Packages: private Docker and OCI Helm. Zot: pull-through cache for Docker Hub and GHCR only.
- **Auth.** Gitea accounts and tokens are the source of truth. Verdaccio authenticates publishers via the Gitea plugin (htpasswd only if the plugin blocks the phase). Private image pulls that need credentials use a Gitea token (image pull secret on k3s). Zot pull from the lab network is unauthenticated. Do not publish to Zot.
- **apps-vm runtimes.** k3s is the runtime for new workloads, with stock Traefik, not hostkit ingress-nginx. Docker Compose exists only for the two legacy applications, one of them PHP. Their data directories are named volumes or bind mounts on the guest disk.
- **CI.** Act Runner on infra-vm. Deploy to apps-vm by kubeconfig (or SSH if kubeconfig-from-runner is blocked). The runner is not installed on apps-vm.
- **Data.** Greenfield. Do not restore the current host k3s state into the guest. Anything still needed from the host cluster is copied manually before cutover.
- **Backup.** `rclone` to Cloudflare R2, installed by Ansible as a systemd timer. Minimum set: PostgreSQL dump, Gitea data, Verdaccio storage, Kellnr storage, Zot storage, legacy Compose volumes, k3s snapshot (SQLite/etcd as shipped by the k3s version) plus persistent volumes that apps cannot rebuild. Retention is an R2 bucket lifecycle rule, not a script that deletes objects. Secrets stay on the guest or in an encrypted file in git.
- **Cutover gate.** Phase 9 runs only after `lab/verify.sh` succeeds. Then stop and disable host `k3s`, `docker-registry`, and `docker-registry-ui`. Then mark deprecated in the README: `scripts/setup/27_k3s.sh`, `scripts/setup/28_registry.sh`, `scripts/setup/31_cloudflared.sh`, and the hostkit home-cluster path. Do not delete those scripts in the cutover change. Do not touch Minikube or port 5050.
- **Host dirt that remains on purpose.** libvirt, `/etc/hosts` lab lines, and the mkcert trust store. Application daemons for Gitea and the registries do not run on the host.

### Execution phases

Phase 0 is this document. Phases 1–9 are later sessions. Before any non-trivial config in a phase, follow [When implementing, use Context7](#when-implementing-use-context7).

| Phase | Work | Context7 before editing |
| --- | --- | --- |
| 0 | This spec and a README pointer. No VMs. | none |
| 1 | Finish libvirt on the host if needed. NAT network, static leases, qcow2 directory, start/shutdown helpers. | libvirt (DHCP host entries) |
| 2 | Create both Debian 12 guests via cloud-init: user, SSH key, hostname, Docker baseline. Sizes from the table above. | cloud-init, libvirt / virt-install |
| 3 | mkcert certs for the lab names on the host. The `infra` and `apps` plays copy them onto the guests. Host `/etc/hosts`. | mkcert, Ansible copy |
| 4 | Compose files for infra-vm, applied by the `infra` play, in order: PostgreSQL + Gitea (Packages enabled), Caddy with mkcert files, Verdaccio, Kellnr, Zot, Act Runner. | Gitea, Caddy, Caddy Docker, Verdaccio, Kellnr (upstream if missing), Zot, Gitea Runner, Ansible docker compose — one query per service |
| 5 | `apps` play: k3s, `registries.yaml` (`docker.io` → Zot, private host → Gitea), Traefik Ingress names, Compose for the two legacy apps. | k3s registries, Docker Compose, Ansible |
| 6 | `infra` play installs the runner kubeconfig for apps-vm. Smoke: npm publish, cargo publish, docker/helm push to Gitea, Pod pull through Zot. | Gitea Actions / runner; k3s pull secrets if Packages requires auth |
| 7 | Plays install the rclone remote and a systemd timer for the minimum set. Lifecycle is an R2 bucket setting. | rclone S3/Cloudflare, Cloudflare R2 lifecycle, Ansible systemd |
| 8 | `lab/verify.sh` as the single acceptance seam. | none beyond the tools the script calls |
| 9 | After green verify: stop host k3s and `:5000` registry units; deprecate the host scripts in the README. | none |

## Testing Decisions

A good test checks behavior visible from the Fedora host: names resolve, HTTPS responds, the cluster node is Ready, the legacy Compose project is up, and a backup object can be listed in R2. It does not assert container image tags, Caddyfile internals, or SQL schema.

- **Module under test.** The lab as one system, through `lab/verify.sh` (Phase 8). That is the only acceptance seam for v1.
- **What verify covers.** DNS records for the lab names; HTTPS to Gitea, Verdaccio, Kellnr, and Zot; `kubectl get nodes` against apps-vm; Compose process status for the legacy apps; `rclone` list of the backup prefix after a real or dry-run backup that actually writes an object.
- **What v1 does not cover.** Unit tests inside containers, restore drills beyond a documented manual restore, performance, and multi-node k3s.
- **Prior art.** Idempotent host scripts under `linux/fedora/scripts/dev/` (`cluster:ensure`, `cluster:status`). verify should be safe to re-run and should fail closed when a check fails.

## Out of Scope

- Changes to Minikube, mise, Tilt, or `ctlptl-registry` on port 5050.
- Sonatype Nexus.
- Cloudflare Tunnel or `cloudflared` as the way to expose this lab (R2 for backup is in scope; Tunnel is not).
- Live migration of the current host k3s datastore into apps-vm.
- Treating a qcow2 copy as the migration plan to another physical server.
- Replacing the two legacy apps with Kubernetes charts.
- Deleting deprecated host scripts.
- Publishing images or charts to Zot.
- A second CI runner on apps-vm.
- Terraform, OpenTofu, or Pulumi for this lab.
- A new shell script per lab service, or an Ansible rewrite of `ensure-net.sh`, `ensure-vms.sh`, `vm-up.sh`, or `vm-down.sh`.
- Issue-tracker publication. There is no `ready-for-agent` label vocabulary in this repo yet. Run `/setup-matt-pocock-skills` before moving this spec to a tracker.

## Further Notes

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
- Guest config is Ansible plus the upstream file for each service (Compose, Caddyfile, `registries.yaml`, systemd timer). A second engine for two local VMs was rejected: Terraform `running` fights `vm-down.sh`, and Ansible tasks that only call `virsh` hide the host scripts without removing them.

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
| libvirt | libvirt | resolve at implementation time | DHCP host, cloud-init |
| mkcert | mkcert | resolve at implementation time | CAROOT, multi-SAN certificate |
| Ansible plays | Ansible | resolve at implementation time | copy, docker compose v2, systemd timer |

Preferred IDs were resolved while writing this spec. Re-resolve at implementation time if a call fails or the docs look stale.
