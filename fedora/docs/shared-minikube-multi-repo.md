# Shared Minikube platform layer (multi-repo)

**Local dev only.** One Minikube cluster (`minikube`) on this laptop. Everything cluster-wide is installed **once** by `mise run cluster:ensure`; repos only deploy their own charts. No per-repo cluster setup, cert-manager, issuers or operators.

**Unrelated:** **Production k3s** runs on another server with its own registry. The lab VMs (`lab/`) serve base images and packages (Zot, Verdaccio, Kellnr): the dev image builds pull from them. Dev images themselves are pushed nowhere.

## What `cluster:ensure` owns

| Layer | What | Where defined |
| ----- | ---- | ------------- |
| Cluster | Minikube (docker driver, Docker as container runtime), fixed subnet `192.168.49.0/24`. No registry: Tilt builds the dev images in the Docker of the node and the pods take them from there | `scripts/dev/ensure-minikube.sh` |
| Lab access of the node | lab CA in `~/.minikube/certs` (the node trusts `zot.lab.local`); the lab firewall accepts the subnet above to infra-vm on tcp/443 (`lab/spec/network-security.md`). The script warns when the node does not reach `zot.lab.local` | `scripts/dev/ensure-minikube.sh`, `lab/ansible/roles/host/libvirt/files/allow-forward.sh` |
| Disk | every run removes untagged image layers in the node and build cache above 20 GB (`NODE_BUILD_CACHE_MAX`). Tilt drops old image tags (`docker_prune_settings` in each Tiltfile). Host Docker: 20 GB build cache limit in `daemon.json` (`scripts/setup/12_docker.sh`) | `scripts/dev/ensure-minikube.sh` |
| Addons | `ingress`, `metrics-server`, `storage-provisioner`, `default-storageclass`, ingress admission webhook CA fix | `scripts/dev/lib/minikube-addons.sh` |
| TLS | cert-manager + **`dev-mkcert`** (mkcert CA) or **`dev-selfsigned`** fallback + trust-manager Bundle | `scripts/dev/lib/platform-*.sh` |
| Operators | CloudNativePG (`cnpg-system`), `plugin-barman-cloud` | `scripts/dev/lib/platform-operators.sh` |
| Versions | `CERT_MANAGER_VERSION`, `TRUST_MANAGER_VERSION`, `CNPG_VERSION`, `BARMAN_PLUGIN_VERSION`, `DEV_TLS_MODE`, `DEV_CLUSTER_ISSUER` | `scripts/dev/platform-versions.env` |
| sslip.io | ingress IP + `<prefix>-<role>.<ip>.sslip.io` | `scripts/dev/lib/dev-sslip.sh`, `scripts/dev/dev-domains.conf` |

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

Reference implementation: parsing-platform (`mise.toml`, repo-root `Tiltfile` — sslip.io hostnames via `dev-sslip.sh` at load time).

## Migrating a repo (template: parsing-platform)

Reference implementation: `parsing-platform`. Copy the shape, not the content:

- `mise.toml`: pins only repo tools (`tilt`, `node`, `yarn`, `helm` for the dev container) and tasks `up` (`depends = ["cluster:ensure"]`, then `tilt up`), `down`, `reset`, `setup`. Cluster tools (`kubectl`, `minikube`) and `cluster:*` tasks are global (`~/.config/mise/config.toml`).
- `Tiltfile`: `allow_k8s_contexts('minikube')`, sslip.io `--set` values from `dev-domains.conf`, one `docker_build` per `Dockerfile.dev` with `live_update`, `helm_resource` for infra, `k8s_yaml(helm())` for services, `local_resource` MCP bridges for the dev container.
- `Dockerfile.dev` per workload (TypeScript + Rust): agent docs in **tool-dev-agents** — skill `app-k8s` → `references/dev-workload-images.md`; copy-paste starters in `docs/how-to/examples/dev-workload-images/`.
- Do not install cert-manager, issuers or CNPG from the repo.

## Not migrated yet

`seo-platform` and `app-skeleton` still install their own cert-manager/issuers on local Minikube. Their release names `cert-manager` / `cert-manager-issuers` collide with the shared layer (`cert-manager` is the same release name, so `helm upgrade --install` here adopts it). Migrate them to `mise run up` + Tilt (see `parsing-platform`) before using the shared cluster.

## Migrating an existing cluster

Old Tilt-owned releases (`cert-manager`, `cloudnative-pg`, `plugin-barman-cloud`) are adopted by `cluster:ensure` (same names). The old `cert-manager-issuers` release (issuer `parsing-platform-selfsigned`) is obsolete for dev:

```bash
helm uninstall cert-manager-issuers -n cert-manager   # optional cleanup
mise run cluster:ensure
```

Or start clean: `mise run cluster:nuke`, then `mise run cluster:ensure`.
