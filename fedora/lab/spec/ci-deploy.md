# CI and deploy

Part of [../SPEC.md](../SPEC.md).

## Runtimes on apps-vm

- k3s is the runtime for new workloads, with stock Traefik and not hostkit ingress-nginx. The cluster is greenfield: host k3s state is not restored. The play downloads the k3s install script with a pinned SHA-256 and then runs it; nothing is piped from the network into a shell.
- Kubelet image GC starts at 60% of the guest disk and frees down to 50%. An image no Pod has used for a week is removed. The limits are a kubelet drop-in, `99-lab-image-gc.conf`.
- Docker Compose exists only for `nadom` (PHP) and `notebook`. Their data is in named volumes on the guest disk.
- Minikube on the host is not a substitute for apps-vm k3s, and the reverse.

## Runners

Two Gitea Act Runners on ci-vm, registered to organization `lab` by the ci play. A later play does not register them again. No runner on infra-vm or apps-vm.

| Runner | Label | Unix user | Runs | Secrets |
| --- | --- | --- | --- | --- |
| `ci-vm-check` | `lab-check` | `check` | lint, tests, and scanners of any branch | none |
| `ci-vm-release` | `lab-release` | `release` | image builds, deploys, package publish | registry, kubeconfig, deploy, and publish tokens |

- Each runner has its own rootless dockerd under its own user. Job containers get no Docker socket and are not privileged. An escape from a `lab-check` job reaches neither the release runner nor its later jobs.
- A workflow that reads a secret runs that job on `lab-release`. A `lab-check` job reads no secret.
- Images are built by rootless `buildkitd` under user `buildkit`, over TCP with mutual TLS. The release runner mounts the client certificate into its jobs. The check runner has none. BuildKit keeps at most 70 GB of cache and runs at most three steps at once. Over that limit it first removes layers that no build has used for 72 hours, and cache mounts only after them.
- Caches of `lab-check` jobs are Docker volumes of user `check`. They never reach BuildKit, so a feature branch cannot poison a release image through them. Every repository mounts them at the same paths:

  | Volume | Path | Holds |
  | --- | --- | --- |
  | `lab-check-yarn` | `/cache/yarn` | `YARN_CACHE_FOLDER` |
  | `lab-check-cargo` | `/cache/cargo` | `home/` is `CARGO_HOME`, `sccache/` is `SCCACHE_DIR`, `target/<repository>/` is `CARGO_TARGET_DIR` |
  | `lab-check-build` | `/cache/build` | `jest/<repository>/`, the transform cache of jest |

- Release builds keep their caches in BuildKit cache mounts. Four ids are the same in every repository, so a crate or a package is downloaded and a dependency is compiled once for all of them: `lab-cargo-registry`, `lab-cargo-git`, `lab-sccache`, `lab-yarn-cache`. A cargo target directory is one mount per project, `<project>-cargo-target`.
- Rust release images are built in `git.lab.local/lab/tool-rust-build:<version>@sha256:<digest>`, the second image of repository `lab/tool-ci-image`: rust, mold, sccache, and the cargo configuration for `cargo.lab.local`.
- Jobs run in `git.lab.local/lab/tool-ci-image:<version>@sha256:<digest>`, built from repository `lab/tool-ci-image`. Workflows name the image by digest, not by tag alone: `REGISTRY_TOKEN` can write packages of `lab`, so a tag could be pushed over. The runner pulls it with the read-only `pull` login in the Docker config of its user; job containers do not see that login. It brings node, yarn, rust, sccache, helm, kubectl, yq, buildx, gitleaks, and cargo-deny at pinned versions with checked downloads. Actions are pinned by commit sha.
- No runner holds a kubeconfig. A deploy job reads one from a repository secret.
- The runners, their dockerd, their job containers, and BuildKit reach the internet only through the proxy on infra-vm, see [network-security.md](network-security.md#egress-proxy).
- A `lab-release` job runs no dependency code: no `yarn install`, `cargo build`, or package script in the job container. Such a job holds `REGISTRY_TOKEN` and the BuildKit client key, and a package script could leave a process behind that reads them. Code generation and installs that an image needs run inside BuildKit, as a stage or a bake target that the image targets read as a named context.

## Compose apps

- Images: `git.lab.local/lab/nadom-php`, `nadom-nginx`, `notebook-next`, `notebook-api`. A floating `latest` is never deployed.
- The code of master-nadom is baked into `nadom-php` and `nadom-nginx`. Volumes hold `image/`, `system/storage/`, `export/`, and the MariaDB data. notebook rebuilds only `next` and `api`.
- Guest directories: `/etc/lab/nadom`, `/etc/lab/notebook`. Ansible creates an env file only when it does not exist. Passwords are not in git.
- nadom has two env files: `/etc/lab/nadom.env` for `php` and `cron` (site URLs, `APP_TAG`, the database name, user, and password) and `/etc/lab/nadom-db.env` for `db` (the same three and the root password). The PHP containers never hold the root password.
- Every service of both projects sets `security_opt: no-new-privileges:true`, `mem_limit`, and `pids_limit`.
- The database is MariaDB 10.11. With `MARIADB_AUTO_UPGRADE` the container upgrades its system tables after a version change and keeps a copy of the old ones in the data volume. Images that come through Zot (`mariadb`, `postgres`, `nginx`) are named with a full version tag (`16.16`, `1.27.5`), so a pull does not move the version. There are no image digests in the Compose files.
- The apps play starts a Compose project only when its images with the `APP_TAG` sha exist in Gitea Packages. On a new lab the registry is empty, so the project stays down until the first `workflow_dispatch` builds the images and the play runs again. The play does not build images and does not load an image archive from the host.
- `SITE_URL` of the shop on the guest is `https://housemaster.od.ua/`, with `https://nadom.lab.local/` in `SITE_URL_ALIASES`.
- `my.cnf`, `99-fix-urls.sh`, and the notebook `nginx.conf` are files in `roles/apps/compose/files`. The play reads nothing from `~/projects/master-nadom` or `~/projects/notebook`, with one exception: a MariaDB dump in `~/projects/master-nadom/docker/db-init` is loaded when that file exists.
- The notebook project has no backup sidecar and no Adminer. Nothing backs these apps up: see the accepted risk in [../SPEC.md](../SPEC.md#accepted-risks). Postgres of notebook starts empty.

Build and deploy are `.gitea/workflows/deploy.yml` through `workflow_dispatch`, on runner `lab-release`:

- Input `deploy` defaults to false: the run builds the images of the repository's `docker-bake.hcl` on the lab BuildKit, pushes `git.lab.local/lab/<image>:<git sha>`, and does not SSH.
- With `deploy` true, the run does SSH `deploy@192.168.130.20` with the sha. `DEPLOY_SSH_KEY` is used only then. The host key comes from repository secret `DEPLOY_KNOWN_HOSTS`, with `StrictHostKeyChecking=yes`.
- User `deploy` is not in group `docker` and has no shell access. It has one `authorized_keys` line per project, each `restrict` with a forced command that names the project, `/usr/local/sbin/lab-compose-deploy nadom` or `... notebook`. The script is root-owned and runs through one `sudoers` line. It takes the project from that argument and a 40-character hex sha from the client, sets `APP_TAG`, and runs `docker-compose pull` and `up -d`. A key deploys its own project only, and nothing else can be asked over it.
- A push to `main` does not start the workflow.
- Registry login user is `ci`, with organization secret `REGISTRY_TOKEN`.
- The sha is the `APP_TAG` line in the guest env.
- Fetch stays on GitHub. Push also writes to `git.lab.local`.

## k3s app deploy

For new workloads only. One chart in the application repository, two releases on the apps-vm node.

| | Prod | Staging |
| --- | --- | --- |
| Namespace | `<app>` | `<app>-staging` |
| Public host (customer client and API) | `https://<app>.me1a.fyi` | `https://staging-<app>.me1a.fyi` |
| Lab host, customer | `<prefix>-customer.192.168.130.20.sslip.io` | `<prefix>-staging-customer.192.168.130.20.sslip.io` |
| Lab host, admin, docs, sandbox, dbgate | `<prefix>-<role>.192.168.130.20.sslip.io` | `<prefix>-staging-<role>.192.168.130.20.sslip.io` |

- Admin, docs, sandbox, and dbgate have only the sslip host. Customer mail and Stripe stay on the public URL.
- The chart's Ingress `tls.hosts` lists only the sslip names and omits `secretName`, so Traefik serves the default certificate.
- An Ingress that has only sslip hosts carries Middleware `lab-host-only`, see [network-security.md](network-security.md#k3s).

Three workflows in the application repository:

- `ci.yml`: every push and pull request, on `lab-check`, no secrets. Lint, type check, unit tests, `helm lint` and `helm template` with the staging and prod values, the secret overlay check against the example, gitleaks, `cargo deny`, and `yarn audit`. The last two block on critical findings only. No image is built.
- `staging.yml`: a push to `staging`, or a manual `workflow_dispatch` on any branch, which deploys that branch to `<app>-staging`. Prod stays safe because `prod.yml` takes only an ancestor of `staging`. The same checks, then `build` and `deploy` on `lab-release`. `build` makes every image listed in the repository's bake file as `git.lab.local/lab/<image>:<git sha>`. `deploy` runs `helm upgrade --atomic` in `<app>-staging` only. A newer push cancels a running build. A started deploy always finishes, and deploys of one namespace run one at a time.
- `prod.yml`: manual `workflow_dispatch` from `main`. Inputs `sha`, `confirm`, `infra`, `rollback`. It fails unless `confirm` is `<app>-prod`, `sha` is an ancestor of `staging`, every image with that tag exists, and `sha` is the release running in `<app>-staging`. It does not build. It runs `helm upgrade --atomic` of the services release in `<app>`, and of the infra release only with `infra: true`. With `rollback: true` the staging check is skipped and `sha` must be in the `helm history` of the prod release. Prod runs never cancel each other.

Branches: work happens on feature branches. A merge to `staging` deploys staging. After a prod deploy, `main` is fast-forwarded to that sha, so `main` is what runs in prod. A push to `main` deploys nothing. A sha that exists only on `main` is not a prod input.

Migrations run forward only, as Helm hooks from the service images. A rollback runs older code on the newer schema, so every migration works with the previous release. There is no dump before a prod deploy: see the accepted risk on k3s backup.

Values: `values.yaml`, then `values-<env>.yaml`, then the secret overlay from repository secrets `<ENV>_INFRA_VALUES` and `<ENV>_SERVICES_VALUES`. The overlays are set by hand in Gitea and are not in git.

Enabling an app is one line in `lab_k3s_apps` and two in `lab_k3s_quota` (`ansible/group_vars/all/main.yml`: `<app>` and `<app>-staging`), then a run of the onboard play from `ansible/`:

```sh
ansible-playbook playbooks/apps/onboard.yml -K --ask-vault-pass
```

It runs only the app contract: role `hostaccess` on infra-vm, then `ci-access.yml` of role `k3s` and the CI access checks of `verify.yml` on apps-vm. It takes every app in the list; a repeated run changes nothing. `site.yml` runs the same tasks. A missing quota line stops the play before it changes anything. The repository is `lab/<app>`. The play creates, once:

- both namespaces with Pod Security `baseline`, the NetworkPolicy, Middleware `lab-host-only`, the memory ResourceQuota, and its LimitRange;
- ServiceAccount `ci-staging` in `<app>-staging` and `ci-prod` in `<app>`, each bound to the stock `admin` ClusterRole plus `lab-ci-cnpg` in its own namespace only;
- repository `lab/<app>` when it is missing, and repository secrets `KUBECONFIG_STAGING` and `KUBECONFIG_PROD` with those tokens, under the fingerprint rule in [registries-auth.md](registries-auth.md);
- pull secret `gitea` in both namespaces, from the token of Gitea user `pull`.

The same play applies a changed quota or a changed `ci-access.yaml.j2`.

Removing a line does not delete the namespaces, the repository, or its secrets. To remove an app, delete its lines in `lab_k3s_apps` and `lab_k3s_quota`, then on apps-vm run `sudo k3s kubectl delete namespace <app> <app>-staging`. This deletes its CloudNativePG data. The workflows do not create namespaces, cluster-scoped objects, or the pull secret. `registries.yaml` has no auth for `git.lab.local`, so the pull secret is per namespace.

There is no per-app Ansible role and no Cloudflare API call from CI. The next app copies this split. Minikube is not this staging environment.

## Postgres

- The apps play installs the CloudNativePG operator once in `cnpg-system`, as a k3s `HelmChart` manifest (`/var/lib/rancher/k3s/server/manifests/cnpg-operator.yaml`, release `cnpg`, chart version `lab_cnpg_chart_version`). Charts and workflows do not install it. No Barman, no cert-manager.
- The chart creates one `Cluster` with `instances: 1` per namespace. Staging and prod do not share data. Several logical databases inside one Cluster are the chart's choice.
- Postgres role passwords are not in git. The chart creates those Secrets once. A later deploy does not rotate them.
- These volumes are not backed up.
