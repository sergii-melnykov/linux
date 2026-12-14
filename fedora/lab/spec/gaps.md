# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Found by reading the code on 2026-12-13; rows 27–35 on 2026-12-14. Nothing here was checked on running guests.

| # | Code today | Spec requires | Phase |
| --- | --- | --- | --- |
| 24 | Workflows of the other `lab` repositories (`parsing-platform`, the Compose apps, the publish workflows) run on `ubuntu-latest` and read deploy or publish secrets there. | Jobs that read a secret run on `lab-release`, the rest on `lab-check`. Done on branches `lab/phase-21-runners` and `lab/phase-21-workflows` (pushed 2026-12-14); the row goes when they are merged into each default branch | 21 |
| 25 | No branch protection in app repositories and no package cleanup rule in Gitea. | As in registries-auth.md | 22 |
| 26 | `verify.yml` knows nothing of ci-vm, its runners, or the CI ServiceAccounts. | Checks listed in SPEC.md Acceptance | 23 |
| 32 | `notebook-compose.yml` still runs the `postgres-s3-backup` sidecar, and the compose role copies its `backup.env` from `~/projects/notebook/deploy/`. Kept until R2 backups are on: the sidecar is the only backup of notebook while the vault holds a placeholder. | No sidecar, no file read from the host home besides the optional dump | 25 |
| 35 | Organization `lab` is public, so Gitea Packages serves every image to an anonymous pull from any host that reaches `git.lab.local`. The pull secrets and the `pull` login add nothing while that holds. | Organization `lab` is private or limited; images need the `pull` token. The runners pull the `ci-tools` job image with a login of their own user, outside the job containers | 22 |
