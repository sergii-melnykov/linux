# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Found by reading the code on 2026-12-13; rows 27–34 on 2026-12-14. Nothing here was checked on running guests.

| # | Code today | Spec requires | Phase |
| --- | --- | --- | --- |
| 22 | The old Act Runner still runs privileged with Docker-in-Docker on infra-vm and mounts the `lab-ci` kubeconfig into every job. Its task `Job CA bundle` reports changed on every run. apps-vm still accepts 22 and 6443 from infra-vm. | No runner on infra-vm; apps-vm accepts 22 and 6443 only from the host and ci-vm | 21 |
| 23 | One ServiceAccount `lab-ci` serves staging and prod. The app workflow creates the pull secret from `REGISTRY_TOKEN`, a token that can push. | `ci-staging` and `ci-prod`, repository kubeconfig secrets, user `pull`, pull secret from the apps play, `REGISTRY_TOKEN` rotated once | 21 |
| 24 | Workflows of the other `lab` repositories (`parsing-platform`, the Compose apps, the publish workflows) run on `ubuntu-latest` and read deploy or publish secrets there. | Jobs that read a secret run on `lab-release`, the rest on `lab-check` | 21 |
| 25 | No branch protection in app repositories and no package cleanup rule in Gitea. | As in registries-auth.md | 22 |
| 26 | `verify.yml` knows nothing of ci-vm, its runners, or the CI ServiceAccounts. | Checks listed in SPEC.md Acceptance | 23 |
| 27 | `DEPLOY_SSH_KEY` is an organization secret, and user `deploy` on apps-vm is in group `docker`. Any `lab` workflow can become root on apps-vm. | Repository secret of `lab/master-nadom` and `lab/notebook` only; `deploy` has no `docker` group and its key runs one forced command | 21 |
| 28 | The compose role logs Docker on apps-vm in to `git.lab.local` as `ci` with the push token, and checks images with it. | apps-vm uses only the token of user `pull` | 21 |
| 29 | `ensure-org-secrets.py` never overwrites a secret. Nothing creates `lab/<app>`. No fingerprint of a secret's source is kept. | Missing app repository is created empty and private; a secret is rewritten only when its source fingerprint changed | 21 |
| 32 | `notebook-compose.yml` still runs the `postgres-s3-backup` sidecar, and the compose role copies its `backup.env` from `~/projects/notebook/deploy/`. Kept until R2 backups are on: the sidecar is the only backup of notebook while the vault holds a placeholder. | No sidecar, no file read from the host home besides the optional dump | 25 |
