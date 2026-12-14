# Registries and auth

Part of [../SPEC.md](../SPEC.md).

## Registries

| Service | Name | Role |
| --- | --- | --- |
| Gitea Packages | `git.lab.local` | private Docker images and OCI Helm charts, shown next to the repository |
| Verdaccio | `npm.lab.local` | private npm (`@me1a/*`) plus proxy cache of the public registry |
| Kellnr | `cargo.lab.local` | private crates plus crates.io proxy (sparse index) |
| Zot | `zot.lab.local` | pull-through cache for Docker Hub and GHCR only |

No Nexus. Caddy terminates TLS and reverse-proxies all four. Private OCI has one write path, Gitea Packages: Zot refuses every push, its admin included.

Clients:

- `docker push git.lab.local/<org>/<app>:<tag>`, `helm push` to `oci://git.lab.local/...`. Gitea Packages keeps the 20 newest versions of each package and deletes older versions past 30 days. The infra play sets that cleanup rule.
- `pnpm publish` / `npm publish` to `https://npm.lab.local`.
- `cargo publish --registry kellnr`. `~/.cargo/config.toml` points crates.io at the Kellnr proxy and declares a separate registry for publish.
- k3s `registries.yaml`: `docker.io` and `ghcr.io` through Zot, `git.lab.local` to Gitea Packages, no auth for `git.lab.local`.
- dockerd on apps-vm mirrors Docker Hub through Zot. A GHCR image is referenced as `zot.lab.local/<path>` because dockerd mirrors only Docker Hub.

## Users

Gitea, Verdaccio, and Kellnr each have their own `admin` and `ci`. Passwords and tokens are generated once on the guest. A later play does not rotate them and does not rewrite Gitea team membership or Kellnr group membership.

- **Gitea.** Backed by PostgreSQL. Registration is closed. `admin` is the site admin and owns organization `lab`. `ci` is not a site admin and can publish packages into `lab`. `pull` can only read packages of `lab`; its token is the pull secret in app namespaces. If a user named `lab` already exists, the play stops and does not delete it. `REGISTRY_TOKEN` is rotated once, because the old token was stored in app namespaces; a marker file on infra-vm keeps a later play from rotating it again.
- **Verdaccio.** No organizations. Anonymous read. Publish rights are the names in `ansible/group_vars/registry_access.yml`, starting with `admin` and `ci`. Verdaccio keeps its own passwords; a Gitea login does not publish to npm. The play adds missing htpasswd entries and does not delete extra ones. `max_users: -1` keeps self-registration off.
- **Kellnr.** Group `lab`, created once. Public crate downloads stay anonymous. Ansible does not assign crate owners.
- **Zot.** User `admin` and group `lab`, anonymous read, no push for anyone. The git list for Zot is only `admin`. There is no `ci` user.

Anonymous read is limited by source address: Caddy refuses apps-vm on npm and cargo. See [network-security.md](network-security.md).

## Organization secrets

Organization `lab` holds Actions secrets `REGISTRY_TOKEN`, `NPM_TOKEN`, `NPM_LAB_TOKEN`, `CARGO_TOKEN`, and `DEPLOY_SSH_KEY`. The play writes each once and does not overwrite it. `NPM_LAB_TOKEN` is the same Verdaccio `ci` token as `NPM_TOKEN`; the lab publish workflow reads `NPM_LAB_TOKEN`. CI tokens stay off the laptop.

## Host client files

The infra play writes the laptop's files for `admin`, so `git`, `pnpm`, `cargo`, `docker`, and `helm` work without a second login.

- One Gitea token serves git, docker, and helm.
- npm and Cargo tokens are their own. The Cargo token goes to `~/.cargo/credentials.toml`, never to `config.toml`.
- Admin UI passwords live in `~/.config/lab/credentials`.
- Running the host mkcert play again does not remove those tokens.

## Repository secrets

Each app repository `lab/<app>` holds:

- `KUBECONFIG_STAGING` and `KUBECONFIG_PROD`: written once by the apps play, see [ci-deploy.md](ci-deploy.md).
- `STAGING_INFRA_VALUES`, `STAGING_SERVICES_VALUES`, `PROD_INFRA_VALUES`, `PROD_SERVICES_VALUES`: app secrets, set by hand, not in git.

Branches `main` and `staging` are protected: no force push, no deletion. The infra play sets the protection for each repository in `lab_k3s_apps`.
