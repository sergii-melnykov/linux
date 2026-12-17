# Registries and auth

Part of [../SPEC.md](../SPEC.md).

## Registries

| Service | Name | Role |
| --- | --- | --- |
| Gitea Packages | `git.lab.local` | private Docker images and OCI Helm charts, shown next to the repository |
| Verdaccio | `npm.lab.local` | private npm (`@me1a/*`) plus proxy cache of the public registry |
| Kellnr | `cargo.lab.local` | private crates plus crates.io proxy (sparse index) |
| Zot | `zot.lab.local` | pull-through cache for Docker Hub, GHCR, and `mcr.microsoft.com` only |

No Nexus. Caddy terminates TLS and reverse-proxies all four. Private OCI has one write path, Gitea Packages: Zot refuses every push, its admin included.

Clients:

- `docker push git.lab.local/<org>/<app>:<tag>`, `helm push` to `oci://git.lab.local/...`. Gitea Packages keeps the 10 newest versions of each package and deletes older versions past 7 days. The infra play sets that cleanup rule (type `container`, which also holds the OCI Helm charts). Gitea has no API for it, so the play writes the rule into its table; the nightly `cleanup_packages` cron of Gitea applies it.
- `pnpm publish` / `npm publish` to `https://npm.lab.local`.
- `cargo publish --registry kellnr`. `~/.cargo/config.toml` points crates.io at the Kellnr proxy and declares a separate registry for publish.
- Each Zot upstream has its own prefix: `docker/` for Docker Hub, `ghcr/` for GHCR, `mcr/` for `mcr.microsoft.com`. A path is asked from one upstream only, so a Docker Hub namespace cannot answer for a GHCR image. Zot accepts Docker manifest media types (`http.compat: docker2s2`): mcr and many Docker Hub tags serve only those.
- Zot retention: a cached image, tagged or untagged, stays while it was pulled or synced within 30 days. The daily garbage collection of Zot deletes the rest and its blobs. An image deleted this way is synced again on the next pull.
- k3s `registries.yaml`: `docker.io` and `ghcr.io` through Zot with a `rewrite` to the prefix, `git.lab.local` to Gitea Packages, no auth for `git.lab.local`.
- dockerd cannot rewrite a mirror path, so on apps-vm, ci-vm, and the host an image from an upstream is referenced as `zot.lab.local/<prefix>/<path>`, Docker Hub included. dockerd has no `registry-mirrors` entry for Zot.

## Users

Gitea, Verdaccio, and Kellnr each have their own `admin` and `ci`. Passwords and tokens are generated once on the guest. A later play does not rotate them and does not rewrite Gitea team membership or Kellnr group membership.

- **Gitea.** Backed by PostgreSQL. Registration is closed. `admin` is the site admin and owns organization `lab`, which is private: Gitea Packages serves its images only to a login. `ci` is not a site admin and can publish packages into `lab`. `pull` can only read packages of `lab`; its token is the pull secret in app namespaces, the Docker login on apps-vm, and the Docker login of the runner users on ci-vm. No token that can write is on apps-vm. If a user named `lab` already exists, the play stops and does not delete it.
- **Verdaccio.** No organizations. Anonymous read. The lab scope `lab_npm_scope` (`@me1a`) has its own rule with no uplink, so a package of that name on npmjs is never merged in. Publish rights exist only in that scope, for the names in `ansible/group_vars/all/registry_access.yml`, starting with `admin` and `ci`. Every other name is a read-only proxy of npmjs. Verdaccio keeps its own passwords; a Gitea login does not publish to npm. The play adds missing htpasswd entries and does not delete extra ones. `max_users: -1` keeps self-registration off.
- **Kellnr.** Group `lab`, created once. Public crate downloads stay anonymous. Ansible does not assign crate owners.
- **Zot.** Users `admin` and `pull`, group `lab`, anonymous read, no push for anyone. There is no `ci` user. `pull` reads only; it is the Docker login on apps-vm, because Zot answers the `/v2/` ping of Docker 20.10 with 401 and that daemon then refuses an anonymous pull. Newer Docker and containerd pull anonymously.

Anonymous read is limited by source address: Caddy refuses apps-vm on npm and cargo. See [network-security.md](network-security.md).

## Organization secrets

Organization `lab` holds Actions secrets `REGISTRY_TOKEN`, `NPM_TOKEN`, `NPM_LAB_TOKEN`, and `CARGO_TOKEN`. `DEPLOY_SSH_KEY` is not an organization secret. The play follows the fingerprint rule below. `NPM_LAB_TOKEN` is the same Verdaccio `ci` token as `NPM_TOKEN`; the lab publish workflow reads `NPM_LAB_TOKEN`. CI tokens stay off the laptop.

## Host client files

The infra play writes the laptop's files for `admin`, so `git`, `pnpm`, `cargo`, `docker`, and `helm` work without a second login.

- One Gitea token serves git, docker, and helm.
- npm and Cargo tokens are their own. The Cargo token goes to `~/.cargo/credentials.toml`, never to `config.toml`.
- Admin UI passwords live in `~/.config/lab/credentials`.
- Every lab entry in those files follows the current infra-vm: a missing entry is added, an entry from an earlier guest is replaced. Lines that are not the lab's are not touched.
- Running the host mkcert play again does not remove those tokens.

## Repository secrets

Each app repository `lab/<app>` holds:

- `KUBECONFIG_STAGING` and `KUBECONFIG_PROD`: written by the apps play, see [ci-deploy.md](ci-deploy.md).
- `STAGING_INFRA_VALUES`, `STAGING_SERVICES_VALUES`, `PROD_INFRA_VALUES`, `PROD_SERVICES_VALUES`: app secrets, set by hand, not in git.

`lab/master-nadom` and `lab/notebook` hold instead `DEPLOY_SSH_KEY`, the key of that one project, and `DEPLOY_KNOWN_HOSTS`, the SSH host key line of apps-vm. The apps play writes `DEPLOY_KNOWN_HOSTS` under the fingerprint rule, so a rebuilt apps-vm gets a new one.

A repository in `lab_k3s_apps` that does not exist is created by the play, empty and private.

**Fingerprint rule.** Gitea never returns a secret, so the play keeps a SHA-256 of each secret's source in `/etc/lab/hostaccess/fingerprints` on infra-vm. It writes a secret when the secret is missing or its fingerprint differs, and at no other time. A repeated run writes nothing. A rebuilt apps-vm gets new kubeconfig secrets on the next run.

Branches `main` and `staging` are protected: no force push, no deletion. The infra play sets the protection for each repository in `lab_k3s_apps` and `lab_compose_repos`, and for `lab/tool-ci-image`.
