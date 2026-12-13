# Fedora Dev Setup

A complete, modular automated setup for Fedora workstations. This setup includes development tools, containerization, virtualization, NVIDIA drivers, and productivity applications.

## 📦 What's Included

### System & Repositories

- **System Updates** - Full system update via DNF
- **RPM Fusion** - Free and non-free repositories for additional software

### Development Tools

- **Git** - Version control with user configuration
- **Node.js / Python** - Via **mise** (Node LTS, pnpm, yarn, Python 3.14); see `config/mise-global.toml` and `10_mise.sh`
- **VS Code** - Microsoft's code editor

### Containerization & Orchestration

- **Docker Engine** - Container runtime with Docker Compose plugin
- **mise** - Tool versions and tasks; global config installs **Node.js LTS**, **pnpm**, **yarn**, **Python**, and the shared Minikube / deploy toolchain: **ctlptl**, pinned **kubectl** / **Helm** (+ **helm-diff** plugin) / **helmfile** / **Minikube**. Repo pins (**Tilt**, Node, Yarn, Helm for the dev container) live in each repo's `mise.toml` (see [parsing-platform `mise.toml`](https://github.com/sergii-melnykov/parsing-platform/blob/main/mise.toml)) and override the global defaults inside the repo; do not duplicate them here
- **k3s** - Lightweight Kubernetes binary for home-server production (`27_k3s.sh` installs only; `hostkit cluster up` starts the cluster)
- **mkcert** - Local TLS CA for `*.local` ingress hostnames
- **Docker Registry** - Local, app-agnostic image registry (systemd, port 5000, Web UI on port 5080, auto-starts on boot)
- **hostkit** - Agnostic CLI for k3s cluster bring-up, mkcert/ACME TLS, firewalld exposure, Cloudflare Tunnel
- **cloudflared** - Cloudflare Tunnel client (opt-in tunnel provisioning via hostkit)
- **jq / yq** - JSON/YAML CLI tools for inspecting deploy artifacts and values files

#### Local Docker Registry

`28_registry.sh` installs a standalone `registry:2` container as a systemd service, plus a
[Joxit Docker Registry UI](https://github.com/Joxit/docker-registry-ui) container for browsing
images in the browser. It belongs to no specific project - any tool on this host
(`docker push`/`pull`, k3s, …) use it at `localhost:5000` today. **Minikube/Tilt** use **`ctlptl-registry` on `:5050`** (see shared Minikube section below).

- Data persisted at `/var/lib/docker-registry/`
- Auto-starts on boot via `docker-registry.service` and `docker-registry-ui.service`
- Web UI at `http://localhost:5080` (proxies API calls to avoid CORS issues)
- Adds `localhost:5000` to `insecure-registries` in `/etc/docker/daemon.json` automatically (HTTP, no TLS) and restarts Docker
- Override port/name via `REGISTRY_PORT`, `REGISTRY_DATA_DIR`, `REGISTRY_NAME`, `REGISTRY_UI_PORT`, `REGISTRY_UI_NAME` env vars before running the script

```bash
# Management
systemctl status docker-registry
systemctl status docker-registry-ui
journalctl -u docker-registry -f
journalctl -u docker-registry-ui -f
curl http://localhost:5000/v2/
xdg-open http://localhost:5080   # or open in browser manually
```

#### Shared local Minikube (multi-repo, Tilt)

One **Minikube** cluster (`minikube`) on this machine, with a shared platform layer installed once by `mise run cluster:ensure`: **`ctlptl-registry` on `localhost:5050`** (Minikube / Tilt images), ingress / metrics-server / storage addons, **cert-manager** with ClusterIssuer **`dev-selfsigned`**, **CloudNativePG** + **barman-cloud** operators, and a shared **sslip.io** hostname helper with a prefix registry (`dev-domains.conf`). **Home k3s** on this laptop may still use **`docker-registry` on `:5000`**; **prod k3s** is on another server with its own registry — unrelated to :5050. Repos must not run `ctlptl apply` or install these themselves.

Scripts in `scripts/dev/`; `~/.local/share/fedora-dev` is a symlink to that directory, created by **`10_mise.sh`** (edits apply immediately; re-run `10_mise.sh` or `ln -sfn` only if the repo moves):

```bash
mise run cluster:ensure   # after reboot or before tilt up
mise run cluster:status
```

Per-repo: `mise run cluster:ensure` once, then `mise run up` / `tilt up` in each repo. Currently migrated: parsing-platform.

Details: [docs/shared-minikube-multi-repo.md](docs/shared-minikube-multi-repo.md).

#### Lab VMs

Planned replacement for **home k3s**, **hostkit** home-cluster, **`docker-registry` on `:5000`**, and Cloudflare Tunnel as a lab exposure path: two Debian 12 KVM guests (infra + apps). **Minikube / `:5050` stay.** Phase 4 has PostgreSQL, Gitea, Caddy for `https://git.lab.local`, Verdaccio at `https://npm.lab.local`, Kellnr at `https://cargo.lab.local`, Zot at `https://zot.lab.local`, and an Act Runner with the Docker executor. Phase 5 installs single-node k3s on apps-vm with stock Traefik and `registries.yaml` (`docker.io` and `ghcr.io` through Zot, `git.lab.local` to Gitea Packages). Phase 6 puts the apps-vm kubeconfig on the infra-vm Act Runner (`https://192.168.130.20:6443`, mounted into every job container), applies a Pod that pulls `docker.io/library/busybox:1.36.1` through Zot, publishes `lab-smoke@1.0.0` to `https://npm.lab.local`, publishes `lab-smoke` `1.0.0` to `https://cargo.lab.local`, and pushes `git.lab.local/lab/lab-smoke:1.0.0` and chart `lab-smoke` `1.0.0` to `oci://git.lab.local/lab`. Phase 7 installs `rclone` and `lab-backup.timer` (03:00, `Persistent=true`) on both guests. The timer runs `rclone copy` of a PostgreSQL dump, the Gitea, Verdaccio, Kellnr, and Zot volumes, a k3s SQLite `.backup`, and `/var/lib/rancher/k3s/storage` to `r2:lab-backup/lab/<guest>/<timestamp>/`. Object expiry is an R2 lifecycle rule on prefix `lab/` (30 days, abort incomplete multipart uploads after 7 days), applied from infra-vm with `aws s3api put-bucket-lifecycle-configuration`. Phase 8 is `bash lab/verify.sh` on the host. It checks `getent hosts` for the six lab names, HTTPS to Gitea, Verdaccio, Kellnr `/api/v1/health`, and Zot `/v2/` using `~/.local/share/lab/tls/rootCA.pem`, `kubectl get nodes` against `https://192.168.130.20:6443`, that every service in `/etc/lab/nadom/compose.yml` and `/etc/lab/notebook/compose.yml` is running, and that `rclone lsf` on infra-vm lists an object under `r2:lab-backup/lab/infra` and `r2:lab-backup/lab/apps`. It does not start a backup. Phase 9 installs `cloudflared` on apps-vm for `housemaster.od.ua` and `notebook.me1a.fyi`. The dashboard move is still manual. Phase 10 is not done. Spec: [lab/SPEC.md](lab/SPEC.md).

The Ubuntu desktop guest `melnykov` is a separate KVM domain, not one of the lab guests. Start, the application icon, and why this is faster than VirtualBox: [docs/how-to-kvm-desktop.md](docs/how-to-kvm-desktop.md).

Phase 1 is the libvirt NAT network `lab` (`192.168.130.0/24`, bridge `virbr-lab`). Static DHCP: `infra-vm` `192.168.130.10`, `apps-vm` `192.168.130.20`. The `default` network is unchanged. Phase 1 and phase 2 are the host play `playbooks/host/libvirt.yml`. It reads `roles/host/libvirt/files/` (`network.xml`, `guests.tsv`, `user-data.yaml.tpl`, `debian-12-image.txt`). It does not configure the guests and it does not start them. The guest login is the user who runs the play, with `~/.ssh/id_ed25519.pub`. Both `infra-vm` and `apps-vm` autostart with the host. `down.yml` stops both until the next boot. Re-running `libvirt.yml` does not start a guest that `down.yml` stopped.

Phase 3 issues one mkcert certificate for `git.lab.local`, `npm.lab.local`, `cargo.lab.local`, `zot.lab.local`, `nadom.lab.local`, and `notebook.lab.local`, plus `sslip-cert.pem` for `*.192.168.130.20.sslip.io`. It maps the `lab.local` names in `/etc/hosts`. The guest plays copy `cert.pem`, `key.pem`, and `rootCA.pem` to `/etc/lab/tls`. The apps play copies the sslip pair and installs it as Traefik's default certificate. Files stay in `~/.local/share/lab/tls`. Run the plays as the login user so mkcert uses that user's CA, not root's.

Before `playbooks/infra/main.yml` or `playbooks/apps/main.yml`, put `/etc/lab/backup/rclone.conf` on each guest, mode `0600`. Start from `lab/ansible/roles/common/backup/files/rclone.conf.example` and replace `ACCESS_KEY`, `SECRET_ACCESS_KEY`, and `ACCOUNT_ID`. The play fails if that file is missing. Keep the filled file on the guest. Do not put it in git or in the Fedora home directory.

Before `playbooks/apps/main.yml` can finish, put `/etc/lab/tunnel/token` on apps-vm, mode `0600`. Start from `lab/ansible/roles/apps/tunnel/files/token.example` and replace the placeholder with the token of a new remotely managed Cloudflare tunnel. The play fails if that file is missing. Keep the filled file on the guest. Do not put it in git. The play installs `cloudflared` and publishes `127.0.0.1:9002` and `127.0.0.1:9001`. In the Cloudflare dashboard, point `housemaster.od.ua` at `http://127.0.0.1:9002` and `notebook.me1a.fyi` at `http://127.0.0.1:9001`, then remove only those two hostnames from the host tunnel. Leave the host `cloudflared` unit running.

```bash
cd lab/ansible
ansible-galaxy collection install -r requirements.yml
ansible-playbook playbooks/host/libvirt.yml --ask-become-pass   # host: network, image, guests; does not start them
ansible-playbook playbooks/host/up.yml --ask-become-pass        # host: start both guests
ansible-playbook playbooks/host/down.yml --ask-become-pass      # host: shut down both guests
ansible-playbook playbooks/host/mkcert.yml --ask-become-pass      # host: mkcert + /etc/hosts
ansible-playbook playbooks/infra/main.yml                       # guest infra-vm
ansible-playbook playbooks/apps/main.yml                        # guest apps-vm
bash ../verify.sh                                          # DNS, HTTPS, node Ready, Compose up, R2 objects
```

#### Kubernetes Deployment (home-server prod)

These scripts install **client tools and host prerequisites** (k3s binary, mise stack, local registry, **hostkit**). They do **not** start k3s — run `sudo hostkit cluster up` after setup. The local registry is provisioned separately and is not app-specific. app-skeleton does not deploy onto this cluster and does not install k3s.

| Script | What it does |
|--------|--------------|
| `26_mkcert.sh` | Installs mkcert + nss-tools; runs `mkcert -install` as `$SUDO_USER` |
| `27_k3s.sh` | Host prep (firewalld, NetworkManager, kernel modules) + k3s binary (not started) |
| `28_registry.sh` | Local Docker registry + Web UI (systemd, ports 5000/5080, auto-starts on boot) |
| `30_hostkit.sh` | Installs **hostkit** CLI to `/usr/local/bin` (+ optional **lego** for Let's Encrypt) |
| `31_cloudflared.sh` | Installs **cloudflared** package (tunnel setup is opt-in via hostkit) |

**After `setup.sh`, start the cluster:**

```bash
sudo hostkit cluster up    # enable/start k3s, ingress-nginx, metrics-server
```

**Stable k3s node name (reboot-safe local-path volumes):**

k3s node identity is pinned to `k3s-home` by default (independent of OS hostname) via `/etc/rancher/k3s/config.yaml`. This prevents local-path PVs from becoming unschedulable when the machine hostname changes after reboot.

```bash
export K3S_NODE_NAME=k3s-home   # optional override (before first cluster up)
sudo hostkit cluster up
```

If the cluster was created before node-name pinning or node identity drifted, reset and redeploy (destroys cluster data):

```bash
sudo hostkit cluster reset --force --up
```

`hostkit cluster reset --force --up` wipes and recreates the cluster.

**Host prep in `27_k3s.sh`:**

- firewalld: trusts pod/service CIDRs (`10.42.0.0/16`, `10.43.0.0/16`), opens kube API **6443/tcp** (HTTP/HTTPS ingress is via Cloudflare Tunnel / localhost, not host firewalld ports)
- NetworkManager: ignores `cni0`, `flannel*`, `veth*` interfaces
- Kernel modules: persists `br_netfilter` and `overlay`
- k3s resolver: `--resolv-conf=/run/systemd/resolve/resolv.conf`
- k3s node name: `--node-name=k3s-home` (override with `K3S_NODE_NAME`; canonical config in `/etc/rancher/k3s/config.yaml` after `hostkit cluster up`)

The local registry is already running after `setup.sh` (started by `28_registry.sh`). No VM required — k3s runs as a systemd service on bare metal.

#### Expose a docker-compose app via ingress-nginx

Use **hostkit** to route a docker-compose application (listening on a host port) through the same `ingress-nginx` and Cloudflare Tunnel as regular k8s apps:

```bash
# Wire myapp (host port 8081) to myapp.example.com via ingress-nginx
hostkit expose docker-app --name myapp --port 8081 --host myapp.example.com

# With TLS secret and custom namespace
hostkit expose docker-app --name myapp --port 8081 --host myapp.example.com \
  --tls-secret myapp-tls --namespace apps

# Remove the generated Service/Endpoints/Ingress
hostkit expose docker-app --name myapp --port 8081 --host myapp.example.com --remove
```

Requirements:
- k3s cluster running with ingress-nginx (`sudo hostkit cluster up`)
- docker-compose app must listen on `0.0.0.0:PORT`, not `127.0.0.1` only
- Add the hostname to your Cloudflare Tunnel (`hostkit tunnel install --hostname ...`)

Local test before tunnel:

```bash
curl -vk --resolve myapp.example.com:443:127.0.0.1 https://myapp.example.com/
```

#### hostkit — cluster, TLS, tunnels

Installed by `30_hostkit.sh` to `/usr/local/bin/hostkit`. App-agnostic; any project on this host can use it.

| Command | Purpose |
|---------|---------|
| `hostkit cluster up` | Start k3s, configure registry mirror, install ingress-nginx + metrics-server |
| `hostkit cert local` | mkcert for internal/LAN hostnames → optional k8s TLS secret |
| `hostkit cert acme` | Let's Encrypt via Porkbun DNS-01 (requires `/etc/hostkit/acme.env`) |
| `hostkit cert ingress-default` | ingress-nginx catch-all cert for HTTPS by IP |
| `hostkit expose docker-app` | Wire docker-compose app (host port) into ingress-nginx |
| `hostkit tunnel install` | cloudflared systemd service (token or config mode) |

**Cloudflare Tunnel** (after `31_cloudflared.sh`):

```bash
sudo hostkit tunnel install --token YOUR_TUNNEL_TOKEN
```

### Applications

- **Google Chrome** - Web browser
- **Google Antigravity** - AI-powered IDE
- **Viber** - Messaging application
- **Telegram** - Messaging application

### Desktop Environment

- **GNOME Extensions** - Including:
  - Vitals (system monitoring)
  - Sound Input & Output Device Chooser
  - Tiling Shell (window management)

### Graphics & AI

- **NVIDIA Drivers** - Automatic detection and installation for NVIDIA GPUs
- **GPU Application Config** - Configures Chrome and VS Code to use discrete GPU
- **Qdrant** - Vector database with FastEmbed GPU-accelerated embeddings (auto-starts on boot)

### Security

- **SSH** - SSH key generation and configuration

### Optional scripts (manual)

See [`scripts/optional/README.md`](scripts/optional/README.md). Not run by `setup.sh`.

- **install-falcon.sh** — CrowdStrike Falcon agent (G2i Box packages + CID); Fedora-friendly `.deb` unpack + SELinux fix
- **install-virtualbox.sh** — VirtualBox with Secure Boot MOK key setup and kernel module signing
- **install-ollama.sh** — Local AI model runner (upstream `ollama.com/install.sh`)

---


## 🚀 Quick Install

### Option 1: Local Install

```bash
git clone https://github.com/sergii-melnykov/linux.git
cd linux/fedora
sudo bash setup.sh
```

### Option 2: Package installs with Ansible

`setup.sh` remains the full entrypoint. [`ansible/workstation.yml`](ansible/workstation.yml) installs the package subset: DNF packages, repos, Flatpak, Docker, and NVIDIA drivers. Needs the `ansible-core` package (`sudo dnf install -y ansible-core`). Run it as the login user.

```bash
cd linux/fedora/ansible
ansible-playbook workstation.yml --ask-become-pass
```

One group: `ansible-playbook workstation.yml --ask-become-pass --tags docker`.

Tags: `update`, `rpm_fusion`, `tools`, `git`, `vscode`, `chrome`, `docker`, `viber`, `telegram`, `nvidia`, `wireshark`, `mkcert`, `cloudflared`. The `nvidia` tag also enables RPM Fusion. Skip the full upgrade with `--skip-tags update`. Log out and back in after the `docker` or `wireshark` tags so the new group membership applies.

### Upgrade container / K8s toolchain

After initial setup, bump Docker, mise (global pinned tools from [`config/mise-global.toml`](config/mise-global.toml)), and k3s:

```bash
cd linux/fedora
sudo bash scripts/update-k8s-toolchain.sh
```

kubectl / Helm / Minikube / helmfile versions change by editing [`config/mise-global.toml`](config/mise-global.toml), then re-running the updater (or `mise install` in a user shell). k3s binary is upgraded but the service is not restarted; run `sudo systemctl restart k3s` when you are ready. Minikube keeps its existing cluster Kubernetes version until you recreate the profile (`minikube delete && minikube start`).

---

## 📋 Script Execution Order

The scripts in `scripts/setup/` run in numerical order (00-31, skipping retired numbers). The order is optimized for dependencies. Package steps in this list also have tags in [`ansible/workstation.yml`](ansible/workstation.yml). `setup.sh` still runs the bash scripts.

1. **00_update.sh** - System updates
2. **01_rpm_fusion.sh** - Third-party repositories
3. **02_tools.sh** - wget, unzip, xclip, jq, yq
4. **03_git.sh** - Version control
5. **06_vscode.sh** - Code editor
6. **07_ssh.sh** - SSH setup
7. **09_chrome.sh** - Web browser
8. **10_mise.sh** - mise + Node LTS / pnpm / yarn / Python and global K8s / Helmfile tools; copies [`config/mise-global.toml`](config/mise-global.toml) to `~/.config/mise/config.toml` and links `~/.local/share/fedora-dev` to `scripts/dev`
9. **12_docker.sh** - Container runtime
10. **15_gnome_extensions.sh** - Desktop extensions
11. **16_viber.sh** - Messaging app
12. **17_telegram.sh** - Messaging app
13. **18_nvidia_drivers.sh** - GPU drivers (auto-detects NVIDIA)
14. **19_gpu_app_config.sh** - GPU application preferences
15. **22_terminal.sh** - Terminal customization
16. **23_wireshark.sh** - Network analyzer
17. **24_rtk.sh** - RTK tooling
18. **25_qdrant.sh** - Vector database with GPU-accelerated FastEmbed embeddings
19. **26_mkcert.sh** - Local TLS CA for production ingress
20. **27_k3s.sh** - k3s binary + host prep for home-server cluster
21. **28_registry.sh** - Local Docker registry + Web UI (systemd, auto-starts on boot)
22. **30_hostkit.sh** - hostkit CLI (cluster, TLS, exposure)
23. **31_cloudflared.sh** - Cloudflare Tunnel client

---

## ⚙️ Features

### Modular Design

Setup scripts live in `scripts/setup/` and run via `setup.sh` in numeric order. Operational tasks (start cluster, TLS, tunnels) use **hostkit** after setup.

You can:

- Run the full setup: `sudo bash setup.sh`
- Run a single setup component: `sudo ./scripts/setup/12_docker.sh`
- Comment out or remove setup scripts you don't need
- Add your own numbered scripts to `scripts/setup/` (e.g., `32_custom.sh`)

### Error Resilience

The main `setup.sh` script continues execution even if individual scripts fail, reporting all failures at the end.

### User-Aware Installation

Scripts detect when run with `sudo` and configure settings for the actual user (not root), including:

- Docker group membership
- mkcert root CA installation
- GNOME extensions
- GPU application preferences

### Hardware Detection

- **NVIDIA GPU**: Automatically detects and skips driver installation if no NVIDIA GPU is present

---

## 🔧 Requirements

- Fedora (tested on recent versions)
- Sudo/root access
- Internet connection

---

## 📝 Post-Installation Notes

### Required Actions

1. **Reboot** - Required for:
   - NVIDIA drivers
   - Docker group membership to take effect
   - Optional VirtualBox (see `scripts/optional/install-virtualbox.sh` for MOK enrollment)

2. **GNOME Extensions** - After reboot:
   - Open the "Extensions" app
   - Enable/configure installed extensions

### Verification Commands

```bash
# Docker
docker --version
docker run hello-world

# mise tools
mise --version
node --version
pnpm --version
yarn --version
python --version
kubectl version --client
helm version
helmfile version
tilt version
ctlptl version
minikube version
k3s --version          # binary installed; cluster not started until: sudo hostkit cluster up
mkcert -CAROOT         # should point to ~/.local/share/mkcert (not /root)
systemctl status docker-registry      # local registry, should be active/running
systemctl status docker-registry-ui   # Web UI, should be active/running
curl http://localhost:5000/v2/        # should return {}
curl http://localhost:5080/           # registry Web UI
jq --version
yq --version

# NVIDIA (if applicable)
nvidia-smi
```

---

## 🛠️ Customization

To modify what gets installed:

1. Edit `setup.sh` to skip specific scripts
2. Modify individual scripts in `scripts/setup/`
3. Add your own numbered setup scripts (e.g., `scripts/setup/32_custom.sh`)

---

## 📄 License

MIT License - Feel free to use and modify
df
