# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Found by reading the code on 2026-12-13; rows 27–35 on 2026-12-14; rows 36–40 on 2026-12-15. Nothing here was checked on running guests.

| # | Code today | Spec requires | Phase |
| --- | --- | --- | --- |
| 32 | `notebook-compose.yml` still runs the `postgres-s3-backup` sidecar, and the compose role copies its `backup.env` from `~/projects/notebook/deploy/`. Kept until R2 backups are on: the sidecar is the only backup of notebook while the vault holds a placeholder. | No sidecar, no file read from the host home besides the optional dump | 25 |
| 36 | app-skeleton has no `values-prod.yaml` in either chart and no `PROD_*` secrets; `checks.sh` checks `envs=(staging)` only; namespace `app-skeleton` is empty. `prod.yml` fails in `helm-deploy.sh` | `ci.yml` checks staging and prod values; `prod.yml` can deploy | 21 |
| 37 | `prod.yml` of app-skeleton and parsing-platform does not move `main` after a prod deploy | `main` is fast-forwarded to the deployed sha | 21 |
| 38 | app-skeleton staging runs Postgres as the Bitnami StatefulSet `postgresql`; the infra chart has no CloudNativePG `Cluster` | One CloudNativePG `Cluster`, `instances: 1`, per namespace | 21 |
| 39 | parsing-platform `staging.yml` runs `yarn install` and `yarn build:async-api` in the `build` job on `lab-release`, next to `REGISTRY_TOKEN` and the BuildKit key | No dependency code in a `lab-release` job | 21 |
| 40 | parsing-platform, master-nadom and notebook name `ci-tools:1.0.0` by tag only | Job image named by digest | 21 |
