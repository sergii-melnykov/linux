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
- **mkcert** - Local TLS CA for the lab (`playbooks/host/mkcert.yml`) and Minikube dev TLS (`26_mkcert.sh`)
- **jq / yq** - JSON/YAML CLI tools for inspecting deploy artifacts and values files

#### Shared local Minikube (multi-repo, Tilt)

One **Minikube** cluster (`minikube`) on this machine, with a shared platform layer installed once by `mise run cluster:ensure`: **`ctlptl-registry` on `localhost:5050`** (Minikube / Tilt images), ingress / metrics-server / storage addons, **cert-manager** with ClusterIssuer **`dev-selfsigned`**, **CloudNativePG** + **barman-cloud** operators, and a shared **sslip.io** hostname helper with a prefix registry (`dev-domains.conf`). **Prod k3s** is on another server with its own registry — unrelated to :5050. Repos must not run `ctlptl apply` or install these themselves.

Scripts in `scripts/dev/`; `~/.local/share/fedora-dev` is a symlink to that directory, created by **`10_mise.sh`** (edits apply immediately; re-run `10_mise.sh` or `ln -sfn` only if the repo moves):

```bash
mise run cluster:ensure   # after reboot or before tilt up
mise run cluster:status
```

Per-repo: `mise run cluster:ensure` once, then `mise run up` / `tilt up` in each repo. Currently migrated: parsing-platform.

Details: [docs/shared-minikube-multi-repo.md](docs/shared-minikube-multi-repo.md).

#### Lab VMs

Replaced the former host k3s, hostkit, `docker-registry` on `:5000`, and host Cloudflare Tunnel (all removed from this repo and the host on 2026-12-14): two Debian 12 KVM guests (infra + apps). **Minikube / `:5050` stay.** Phase 4 has PostgreSQL, Gitea, Caddy for `https://git.lab.local`, Verdaccio at `https://npm.lab.local`, Kellnr at `https://cargo.lab.local`, Zot at `https://zot.lab.local`, and an Act Runner with the Docker executor. Phase 5 installs single-node k3s on apps-vm with stock Traefik and `registries.yaml` (`docker.io` and `ghcr.io` through Zot, `git.lab.local` to Gitea Packages). Phase 6 puts the apps-vm kubeconfig on the infra-vm Act Runner (`https://192.168.130.20:6443`, mounted into every job container), applies a Pod that pulls `docker.io/library/busybox:1.36.1` through Zot, publishes `lab-smoke@1.0.0` to `https://npm.lab.local`, publishes `lab-smoke` `1.0.0` to `https://cargo.lab.local`, and pushes `git.lab.local/lab/lab-smoke:1.0.0` and chart `lab-smoke` `1.0.0` to `oci://git.lab.local/lab`. Backup covers only the two public Compose apps on apps-vm: `lab-backup.timer` (03:00, `Persistent=true`) uploads `notebook.sql.gz`, `nadom.sql.gz`, and `nadom-image.tar` to `r2:lab-backup/lab/apps/<timestamp>/`. infra-vm and k3s are not backed up. Expiry (30 days under `lab/`, abort incomplete multipart uploads after 7 days) is a lifecycle rule set once in the Cloudflare dashboard. Acceptance is `playbooks/verify.yml`, the last play of `site.yml`. Phase 9 installs `cloudflared` on apps-vm for `housemaster.od.ua` and `notebook.me1a.fyi`. The dashboard move is still manual. Phase 10 is done. Spec: [lab/SPEC.md](lab/SPEC.md).

The Ubuntu desktop guest `melnykov` is a separate KVM domain, not one of the lab guests. Start, the application icon, and why this is faster than VirtualBox: [docs/how-to-kvm-desktop.md](docs/how-to-kvm-desktop.md).

Phase 1 is the libvirt NAT network `lab` (`192.168.130.0/24`, bridge `virbr-lab`). Static DHCP: `infra-vm` `192.168.130.10`, `apps-vm` `192.168.130.20`. The `default` network is unchanged. Phase 1 and phase 2 are the host play `playbooks/host/libvirt.yml`. It reads `roles/host/libvirt/files/` (`network.xml`, `guests.tsv`, `user-data.yaml.tpl`, `debian-12-image.txt`). It does not configure the guests and it does not start them. The guest login is the user who runs the play, with `~/.ssh/id_ed25519.pub`. Both `infra-vm` and `apps-vm` autostart with the host. `down.yml` stops both until the next boot. Re-running `libvirt.yml` does not start a guest that `down.yml` stopped.

Phase 3 issues one mkcert certificate for `git.lab.local`, `npm.lab.local`, `cargo.lab.local`, `zot.lab.local`, `nadom.lab.local`, and `notebook.lab.local`, plus `sslip-cert.pem` for `*.192.168.130.20.sslip.io`. It maps the `lab.local` names in `/etc/hosts`. The guest plays copy `cert.pem`, `key.pem`, and `rootCA.pem` to `/etc/lab/tls`. The apps play copies the sslip pair and installs it as Traefik's default certificate. Files stay in `~/.local/share/lab/tls`. Run the plays as the login user so mkcert uses that user's CA, not root's.

Secrets live in `lab/ansible/group_vars/all/vault.yml`, an `ansible-vault` file: the Cloudflare tunnel token and the R2 account id and keys (key scoped to bucket `lab-backup`). Fill it once with `ansible-vault edit`; the run fails while a value is `CHANGE_ME`. Nothing else is placed on a guest by hand. Compose apps start only after their images exist in Gitea Packages: run the app's `workflow_dispatch` build, then run the apps play again. In the Cloudflare dashboard, point `housemaster.od.ua` at `http://127.0.0.1:9002` and `notebook.me1a.fyi` at `http://127.0.0.1:9001`, then remove only those two hostnames from the host tunnel. Leave the host `cloudflared` unit running.

```bash
cd lab/ansible
ansible-galaxy collection install -r requirements.yml
ansible-vault encrypt group_vars/all/vault.yml                 # once; then: ansible-vault edit group_vars/all/vault.yml
ansible-playbook playbooks/site.yml -K --ask-vault-pass        # the whole lab, ends with verify.yml; safe to repeat
ansible-playbook playbooks/host/down.yml -K                    # shut down both guests (never part of site.yml)
```

Each play under `playbooks/` still runs alone for a partial change, for example `ansible-playbook playbooks/apps/main.yml --ask-vault-pass`.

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

Tags: `update`, `rpm_fusion`, `tools`, `git`, `vscode`, `chrome`, `docker`, `viber`, `telegram`, `nvidia`, `wireshark`, `mkcert`. The `nvidia` tag also enables RPM Fusion. Skip the full upgrade with `--skip-tags update`. Log out and back in after the `docker` or `wireshark` tags so the new group membership applies.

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
18. **26_mkcert.sh** - Local TLS CA (lab, Minikube)

---

## ⚙️ Features

### Modular Design

Setup scripts live in `scripts/setup/` and run via `setup.sh` in numeric order.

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
mkcert -CAROOT         # should point to ~/.local/share/mkcert (not /root)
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
