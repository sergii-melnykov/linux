# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Found by reading the code on 2026-12-13; rows 27–35 on 2026-12-14. Nothing here was checked on running guests.

| # | Code today | Spec requires | Phase |
| --- | --- | --- | --- |
| 32 | `notebook-compose.yml` still runs the `postgres-s3-backup` sidecar, and the compose role copies its `backup.env` from `~/projects/notebook/deploy/`. Kept until R2 backups are on: the sidecar is the only backup of notebook while the vault holds a placeholder. | No sidecar, no file read from the host home besides the optional dump | 25 |
