# CI and deploy

Part of [../SPEC.md](../SPEC.md).

## Runtimes on apps-vm

- k3s is the runtime for new workloads, with stock Traefik and not hostkit ingress-nginx. The cluster is greenfield: host k3s state is not restored.
- Docker Compose exists only for `nadom` (PHP) and `notebook`. Their data is in named volumes on the guest disk.
- Minikube on the host is not a substitute for apps-vm k3s, and the reverse.

## Runner

Gitea Act Runner on infra-vm, Docker executor, registered to organization `lab`. A later play does not register it again. No runner on apps-vm.

The runner reaches the apps-vm API at `https://192.168.130.20:6443` with the kubeconfig mounted at `/etc/gitea-runner/kubeconfig`. That file holds the token of ServiceAccount `lab-ci/lab-ci`, never the k3s admin file. The apps play installs it on infra-vm. The infra play writes only a placeholder and replaces a k3s admin kubeconfig it finds.

## Compose apps

- Images: `git.lab.local/lab/nadom-php`, `nadom-nginx`, `notebook-next`, `notebook-api`. A floating `latest` is never deployed.
- The code of master-nadom is baked into `nadom-php` and `nadom-nginx`. Volumes hold `image/`, `system/storage/`, `export/`, and the MariaDB data. notebook rebuilds only `next` and `api`.
- Guest directories: `/etc/lab/nadom`, `/etc/lab/notebook`. Ansible creates the env file only when it does not exist. Passwords are not in git.
- The apps play starts a Compose project only when its images with the `APP_TAG` sha exist in Gitea Packages. On a new lab the registry is empty, so the project stays down until the first `workflow_dispatch` builds the images and the play runs again. The play does not build images and does not load an image archive from the host.
- `SITE_URL` of the shop on the guest is `https://nadom.lab.local/`.
- A MariaDB dump is loaded from `docker/db-init` when that file exists. Postgres of notebook starts empty. Moving live data is in [backup.md](backup.md).

Build and deploy are `.gitea/workflows/deploy.yml` through `workflow_dispatch`:

- Input `deploy` defaults to false: the run pushes `git.lab.local/lab/<image>:<git sha>` and does not SSH.
- With `deploy` true, the run does SSH `deploy@192.168.130.20` and `docker-compose up -d`. `DEPLOY_SSH_KEY` is used only then.
- A push to `main` does not start the workflow.
- Registry login user is `ci`, with organization secret `REGISTRY_TOKEN`.
- The sha is the `APP_TAG` line in the guest env.
- Fetch stays on GitHub. Push also writes to `git.lab.local`.

## k3s app deploy

For new workloads only. One chart in the application repository, two releases on the apps-vm node.

| | Prod | Staging |
| --- | --- | --- |
| Namespace | `<app>` | `<app>-staging` |
| Public host (customer client and API) | `https://<app>.apps.me1a.fyi` | `https://<app>.staging.apps.me1a.fyi` |
| Lab host, customer | `<prefix>-customer.192.168.130.20.sslip.io` | `<prefix>-staging-customer.192.168.130.20.sslip.io` |
| Lab host, admin, docs, sandbox, dbgate | `<prefix>-<role>.192.168.130.20.sslip.io` | `<prefix>-staging-<role>.192.168.130.20.sslip.io` |

- Admin, docs, sandbox, and dbgate have only the sslip host. Customer mail and Stripe stay on the public URL.
- The chart's Ingress `tls.hosts` lists only the sslip names and omits `secretName`, so Traefik serves the default certificate.
- A push to branch `staging` builds `git.lab.local/lab/<app>:<git sha>` and runs `helm upgrade` only in `<app>-staging`.
- A push to `main` does not deploy.
- Prod is a manual `workflow_dispatch` of a sha that `staging` already built and that runs in `<app>-staging`. It runs `helm upgrade` in `<app>` and does not build again. A sha that exists only on `main` is not a prod input.
- The job container brings `helm` and `kubectl`.

Enabling an app is one line in `lab_k3s_apps` (`ansible/group_vars/all`) and a run of the apps play. That play creates both namespaces with Pod Security `baseline`, the NetworkPolicy, and RoleBindings of `lab-ci` to the stock `admin` ClusterRole plus `lab-ci-cnpg`, in those two namespaces only. Removing a line does not delete the namespaces.

The workflow does not create namespaces or cluster-scoped objects. It creates the `imagePullSecret` from `REGISTRY_TOKEN` once and does not overwrite it. `registries.yaml` has no auth for `git.lab.local`, so the pull secret is per namespace.

There is no per-app Ansible role and no Cloudflare API call from CI. The next app copies this split. Minikube is not this staging environment.

## Postgres

- The apps play installs the CloudNativePG operator once in `cnpg-system`, as a k3s `HelmChart` manifest (`/var/lib/rancher/k3s/server/manifests/cnpg-operator.yaml`, release `cnpg`, chart version `lab_cnpg_chart_version`). Charts and workflows do not install it. No Barman, no cert-manager.
- The chart creates one `Cluster` with `instances: 1` per namespace. Staging and prod do not share data. Several logical databases inside one Cluster are the chart's choice.
- Postgres role passwords are not in git. The chart creates those Secrets once. A later deploy does not rotate them.
- These volumes are not backed up. See [backup.md](backup.md).
