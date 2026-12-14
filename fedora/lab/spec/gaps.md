# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Found by reading the code on 2026-12-13; rows 27–35 on 2026-12-14. Nothing here was checked on running guests.

| # | Code today | Spec requires | Phase |
| --- | --- | --- | --- |
| 24 | The workflows of `app-skeleton` and `parsing-platform` for the two runner labels are on branch `lab/phase-21-workflows`, not yet merged into `staging`. Their default branches still name `ubuntu-latest`, which no runner serves. | Jobs that read a secret run on `lab-release`, the rest on `lab-check` | 21 |
| 26 | `verify.yml` knows nothing of ci-vm, its runners, or the CI ServiceAccounts. | Checks listed in SPEC.md Acceptance | 23 |
| 32 | `notebook-compose.yml` still runs the `postgres-s3-backup` sidecar, and the compose role copies its `backup.env` from `~/projects/notebook/deploy/`. Kept until R2 backups are on: the sidecar is the only backup of notebook while the vault holds a placeholder. | No sidecar, no file read from the host home besides the optional dump | 25 |
