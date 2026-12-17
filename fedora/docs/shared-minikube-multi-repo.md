# Shared Minikube platform layer (multi-repo)

**Local dev only.** One Minikube cluster (`minikube`) on this laptop. Everything cluster-wide is installed **once** by `mise run cluster:ensure`; repos only deploy their own charts. No per-repo cluster setup, cert-manager, issuers or operators.

**Unrelated:** **Production k3s** runs on another server with its own registry. The lab VMs (`lab/`) serve base images and packages (Zot, Verdaccio, Kellnr): the dev image builds pull from them. Dev images themselves are pushed nowhere.

## What `cluster:ensure` owns

| Layer | What | Where defined |
| ----- | ---- | ------------- |
| Cluster | Minikube (docker driver, Docker as container runtime), fixed subnet `192.168.49.0/24`. No registry: Tilt builds the dev images in the Docker of the node and the pods take them from there | `scripts/dev/ensure-minikube.sh` |
| Lab access of the node | lab CA in `~/.minikube/certs` (the node trusts `zot.lab.local`); the lab firewall accepts the subnet above to infra-vm on tcp/443 (`lab/spec/network-security.md`). The script warns when the node does not reach `zot.lab.local` | `scripts/dev/ensure-minikube.sh`, `lab/ansible/roles/host/libvirt/files/allow-forward.sh` |
| Disk | every run removes untagged image layers in the node and build cache above 10 GB (`NODE_BUILD_CACHE_MAX`). Tilt drops old image tags (`docker_prune_settings` in the Tilt module). Host Docker: 20 GB build cache limit in `daemon.json` (`scripts/setup/12_docker.sh`) | `scripts/dev/ensure-minikube.sh` |
| Addons | `ingress`, `metrics-server`, `storage-provisioner`, `default-storageclass`, ingress admission webhook CA fix | `scripts/dev/lib/minikube-addons.sh` |
| TLS | cert-manager + **`dev-mkcert`** (mkcert CA) or **`dev-selfsigned`** fallback + trust-manager Bundle | `scripts/dev/lib/platform-*.sh` |
| Operators | CloudNativePG (`cnpg-system`), `plugin-barman-cloud` | `scripts/dev/lib/platform-operators.sh` |
| Versions | `CERT_MANAGER_VERSION`, `TRUST_MANAGER_VERSION`, `CNPG_VERSION`, `BARMAN_PLUGIN_VERSION`, `DEV_TLS_MODE`, `DEV_CLUSTER_ISSUER` | `scripts/dev/platform-versions.env` |
| sslip.io | ingress IP + `<prefix>-<role>.<ip>.sslip.io` | `scripts/dev/lib/dev-sslip.sh`, `scripts/dev/dev-domains.conf` |
| Tilt module | what every repo's Tiltfile shares: settings, dev image builds, sslip.io names, MCP bridges, and the Dockerfiles of the Node base and the Rust runtime image (not installed by `cluster:ensure`; loaded by each Tiltfile) | `scripts/dev/tilt/` |

All steps are idempotent (`helm upgrade --install`, `kubectl apply`). Scripts are installed to `~/.local/share/fedora-dev/` by `scripts/setup/10_mise.sh` (re-run it after changing anything here).

```bash
mise run cluster:ensure   # after reboot or before tilt up
mise run cluster:status
mise run cluster:nuke     # delete the cluster with the dev data and dev images of ALL repos (asks for confirmation)
```

After reboot, `cluster:ensure` starts the node again. `mise run cluster:status` shows the disk use of the node's Docker and of the host's.

A cluster made before the registry was removed runs containerd; `cluster:ensure` refuses it and asks for `cluster:nuke`.

## Using it from a repo

- **Images:** no `default_registry` in the Tiltfile. Tilt sees Minikube on the Docker runtime and builds in the node's Docker; nothing is pushed or pulled.
- **Tiltfile:** load the shared module and call it (section below).
- **DNS (hostname):** sslip.io via `dev-sslip.sh` — not TLS.
- **TLS:** `cert-manager.io/cluster-issuer: dev-mkcert` when mkcert is installed (`scripts/setup/26_mkcert.sh`); else `dev-selfsigned`. Do not install your own cert-manager or ClusterIssuer for local dev.
- **Host Node (codegen, curl):** `export NODE_EXTRA_CA_CERTS="$(mkcert -CAROOT)/rootCA.pem"`.
- **CA rotation:** `mise run cluster:sync-mkcert-ca`.
- **Operators:** Postgres via CNPG `Cluster` CRs works out of the box; do not install `cloudnative-pg` per repo.
- **Hostnames:** source `~/.local/share/fedora-dev/lib/dev-sslip.sh` and call `dev_sslip_fqdn <repo> <role>`:

  ```bash
  source ~/.local/share/fedora-dev/lib/dev-sslip.sh
  dev_sslip_fqdn parsing app      # parsing-app.192.168.49.2.sslip.io
  ```

  `<repo>` must be registered in `dev-domains.conf` (`repo=prefix`, prefixes unique; collisions fail). Currently: `parsing`, `seo`, `app`.

## Tilt module

`scripts/dev/tilt/Tiltfile`, loaded by its installed path (`load()` takes a literal, so `load_dynamic`):

```python
dev = load_dynamic(os.getenv('HOME', '') + '/.local/share/fedora-dev/tilt/Tiltfile')
dev['settings']()
domains = dev['domains']('parsing', {'customer': 'app', 'admin': 'admin'})
dev['node_base']('parsing-dev-node-base', NODE_WORKSPACES)
node_images = dev['node_workloads'](BUILDS, ['tsconfig.json'])
rust = dev['rust_workloads'](RUST_SERVICES, RUST_SOURCES)
dev['mcp_bridges']('parsing-platform', '8765', '8766', '10350')
```

| Function | What it does |
| -------- | ------------ |
| `settings()` | `allow_k8s_contexts('minikube')`, one update at a time, keep one image per name |
| `domains(key, {name: role})` | sslip.io host names from `dev-domains.conf` |
| `helm_flags(*values)`, `helm_set_escape(s)` | flags of `helm_resource`; comma escape for `--set` |
| `lab_secrets()`, `lab_extra_hosts(*hosts)` | lab CA build secret and addresses of lab names for a `docker_build` of the repo's own |
| `node_base(image, workspaces, node_image=)` | base image of the Node dev images: `yarn install` of all workspaces (`Dockerfile.node-base`; default `node:*-bookworm-slim`). The name differs per repo (`parsing-dev-node-base`): the repos share the Docker of the node, and the image prune of one Tiltfile would remove a base image of the same name that another repo built |
| `node_workloads(builds, root_context)` | one image per `Dockerfile.dev` (`FROM <key>-dev-node-base`), `live_update` of the sources into `/app` |
| `rust_workloads(services, sources, runtime_image=)` | resource `rust-build`: `cargo build --workspace --bins` on the host through `with-build-lock.sh`, binaries staged in `.dev-bin/<image>/bin`; optional `rust-assets` for run-time directories; one image per service from `Dockerfile.rust-runtime`; `live_update` copies the binary and restarts the process |
| `mcp_bridges(name, k8s_port, tilt_port, session_port)` | resources `k8s-mcp` and `tilt-mcp` for the dev container |

Rules the module keeps for all repos:

- **One heavy build at a time on the host.** `with-build-lock.sh` (host-wide `flock`, `nice`, half the cores) wraps every cargo build; the `yarn install` step of the Node base image waits on the BuildKit mount `lab-build-lock`; Tilt runs one update at a time.
- **Rust is compiled once**, on the host, in the `target/` that `cargo test` and the editor use. No compiler in an image or a pod.
- **glibc of the Rust runtime image is not older than the host's**, which links the binaries: `debian:forky-slim` (testing). With an older one a binary fails with `version GLIBC_x.y not found`; pass `runtime_image=` to change it.
- **No package caches in images or BuildKit mounts.** The lab Verdaccio and Kellnr serve the packages from this host.

The functions run in the repo that calls them, so relative paths are paths of that repo. Edits here apply at the next Tiltfile load of each repo (the installed path is a symlink).

Reference implementations: parsing-platform (Node + Rust), app-skeleton (Rust services with run-time files), seo-platform (Node only, Alpine base).

## Migrating a repo (template: parsing-platform)

Reference implementation: `parsing-platform`. Copy the shape, not the content:

- `mise.toml`: pins only repo tools (`tilt`, `node`, `yarn`, `helm` for the dev container) and tasks `up` (`depends = ["cluster:ensure"]`, then `tilt up`), `down`, `reset`, `setup`. Cluster tools (`kubectl`, `minikube`) and `cluster:*` tasks are global (`~/.config/mise/config.toml`).
- `Tiltfile`: the shared module for settings, sslip.io names, dev images and MCP bridges; the repo's own part is the lists (workspaces, workloads, Rust services), `helm_resource` for infra, `k8s_yaml(helm())` for services and the `k8s_resource` wiring.
- `Dockerfile.dev` per Node workload; Rust services need none. `Cargo.toml`: `[profile.dev] debug = "line-tables-only"`; `.gitignore`: `.dev-bin/`. Agent docs in **tool-dev-agents** — skill `app-k8s` → `references/dev-workload-images.md`; copy-paste starters in `docs/how-to/examples/dev-workload-images/`.
- Do not install cert-manager, issuers or CNPG from the repo.

## Migrating an existing cluster

Old Tilt-owned releases (`cert-manager`, `cloudnative-pg`, `plugin-barman-cloud`) are adopted by `cluster:ensure` (same names). The old `cert-manager-issuers` release (issuer `parsing-platform-selfsigned`) is obsolete for dev:

```bash
helm uninstall cert-manager-issuers -n cert-manager   # optional cleanup
mise run cluster:ensure
```

Or start clean: `mise run cluster:nuke`, then `mise run cluster:ensure`.
