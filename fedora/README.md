# Fedora Dev Setup

A complete, modular automated setup for Fedora workstations. This setup includes development tools, containerization, virtualization, NVIDIA drivers, and productivity applications.

## 📦 What's Included

### System & Repositories

- **System Updates** - Full system update via DNF
- **RPM Fusion** - Free and non-free repositories for additional software

### Development Tools

- **Git** - Version control with user configuration
- **Node.js / Python** - Via **mise** (Node LTS, yarn, Python 3.14); see `config/mise-global.toml` and `10_mise.sh`
- **VS Code** - Microsoft's code editor

### Containerization & Orchestration

- **Docker Engine** - Container runtime with Docker Compose plugin
- **mise** - Tool versions and tasks; global config installs **Node.js LTS**, **yarn**, **Python**, and the shared Minikube toolchain: pinned **kubectl** / **Helm** / **Minikube**. Repo pins (**Tilt**, Node, Yarn, Helm for the dev container) live in each repo's `mise.toml` (see [parsing-platform `mise.toml`](https://github.com/sergii-melnykov/parsing-platform/blob/main/mise.toml)) and override the global defaults inside the repo; do not duplicate them here
- **mkcert** - Local TLS CA for the lab (`playbooks/host/mkcert.yml`) and Minikube dev TLS (`26_mkcert.sh`)
- **jq / yq** - JSON/YAML CLI tools for inspecting deploy artifacts and values files

#### Shared local Minikube (multi-repo, Tilt)

One **Minikube** cluster (`minikube`) on this machine, with a shared platform layer installed once by `mise run cluster:ensure`: no image registry (Tilt builds the dev images in the Docker of the node), ingress / metrics-server / storage addons, **cert-manager** with ClusterIssuer **`dev-selfsigned`**, **CloudNativePG** + **barman-cloud** operators, and a shared **sslip.io** hostname helper with a prefix registry (`dev-domains.conf`). **Prod k3s** is on another server with its own registry — unrelated to :5050. Repos must not run `ctlptl apply` or install these themselves.

Scripts in `scripts/dev/`; `~/.local/share/fedora-dev` is a symlink to that directory, created by **`10_mise.sh`** (edits apply immediately; re-run `10_mise.sh` or `ln -sfn` only if the repo moves). `scripts/dev/tilt/` is the Tilt module the Tiltfile of every repo loads: shared settings, the dev image builds (Node base, Rust compiled on the host), sslip.io names and MCP bridges — see [docs/shared-minikube-multi-repo.md](docs/shared-minikube-multi-repo.md).

Cluster tasks:

```bash
mise run cluster:ensure   # after reboot or before tilt up
mise run cluster:status
```

Per-repo: `mise run cluster:ensure` once, then `mise run up` / `tilt up` in each repo. Currently migrated: parsing-platform.

Details: [docs/shared-minikube-multi-repo.md](docs/shared-minikube-multi-repo.md). Dev TLS (mkcert CA + cert-manager): [docs/adr-dev-tls-mkcert.md](docs/adr-dev-tls-mkcert.md).

#### Lab VMs

Three Debian 12 KVM guests on the libvirt NAT network `lab` (`192.168.130.0/24`), built and configured by one Ansible run. They replaced the former host k3s, hostkit, `docker-registry` on `:5000`, and the host Cloudflare Tunnel. **Minikube stays** (its registry on `:5050` was removed later: Tilt builds in the node).

| Guest | Address | Runs |
| --- | --- | --- |
| `infra-vm` | `192.168.130.10` | Caddy, Gitea + PostgreSQL (`git.lab.local`), Verdaccio (`npm.lab.local`), Kellnr (`cargo.lab.local`), Zot (`zot.lab.local`) |
| `apps-vm` | `192.168.130.20` | single-node k3s with stock Traefik, Docker Compose for `nadom` and `notebook`, `cloudflared` |
| `ci-vm` | `192.168.130.30` | two rootless Gitea runners (`lab-check`, `lab-release`) and rootless BuildKit |

```bash
cd lab/ansible
ansible-galaxy collection install -r requirements.yml
ansible-vault edit group_vars/all/vault.yml                    # once: tunnel token and R2 keys
ansible-playbook playbooks/site.yml -K --ask-vault-pass        # the whole lab, ends with verify.yml; safe to repeat
ansible-playbook playbooks/host/down.yml -K                    # shut down the three guests (never part of site.yml)
```

- Run as the login user, not root: mkcert uses that user's CA, and the guest login is that user with `~/.ssh/id_ed25519.pub`.
- The run fails while a vault value is `CHANGE_ME`. Nothing else is placed on a guest by hand.
- Each play under `playbooks/` also runs alone for a partial change, for example `ansible-playbook playbooks/apps/main.yml --ask-vault-pass`.
- The guests autostart with the host. `down.yml` stops them until the next boot.
- Compose apps start only after their images exist in Gitea Packages: run the app's `workflow_dispatch` build, then the apps play again.
- Cloudflare is set by hand, once: tunnel hostnames, Access policies, and the R2 lifecycle rule.
- Only the two Compose apps on apps-vm are backed up, to R2. infra-vm, ci-vm, and k3s are not.

Everything else is in the spec: [lab/SPEC.md](lab/SPEC.md).

Desktop VMs outside the lab run as plain KVM/libvirt domains, not VirtualBox. How to create or import one, open its screen, and why KVM is better here: [docs/how-to-kvm-desktop.md](docs/how-to-kvm-desktop.md).

### Applications

- **Google Chrome** - Web browser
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

---

## 🚀 Quick Install

### Local Install

Fresh OS install first (LUKS + Btrfs): [docs/install-luks-btrfs.md](docs/install-luks-btrfs.md). Then:

```bash
git clone https://github.com/sergii-melnykov/linux.git
cd linux/fedora
sudo bash setup.sh
```

### Upgrade container / K8s toolchain

Docker comes from the docker-ce repo, so a system upgrade bumps it. Global tools (kubectl / Helm / Minikube …) are pinned in [`config/mise-global.toml`](config/mise-global.toml): edit the pins, then re-apply:

```bash
cd linux/fedora
sudo dnf upgrade -y                  # system + Docker
sudo bash scripts/setup/10_mise.sh   # copy mise-global.toml, mise install
```

Minikube keeps its existing cluster Kubernetes version until you recreate the profile (`minikube delete && minikube start`).

---

## 📋 Script Execution Order

The scripts in `scripts/setup/` run in numerical order (00-31, skipping retired numbers). The order is optimized for dependencies.

1. **00_update.sh** - System updates
2. **01_rpm_fusion.sh** - Third-party repositories
3. **02_tools.sh** - wget, unzip, xclip, jq, yq
4. **03_git.sh** - Version control
5. **06_vscode.sh** - Code editor
6. **07_ssh.sh** - SSH setup
7. **09_chrome.sh** - Web browser
8. **10_mise.sh** - mise + Node LTS / yarn / Python and global K8s tools; copies [`config/mise-global.toml`](config/mise-global.toml) to `~/.config/mise/config.toml` and links `~/.local/share/fedora-dev` to `scripts/dev`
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
yarn --version
python --version
kubectl version --client
helm version
tilt version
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
