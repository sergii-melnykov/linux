# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Found by reading the code on 2026-12-13. Nothing here was checked on running guests.

| # | Code today | Spec requires | Phase |
| --- | --- | --- | --- |
| 17 | The README tells the reader to place `rclone.conf` and the token on the guests by hand and to run `verify.sh`. | One command, vault, the new backup scope | 17 |
| 18 | Host `k3s`, `docker-registry`, `docker-registry-ui`, `master-nadom.service`, and `notebook.service` still run. No `host/cutover.yml`. | Stopped by an explicit cutover play | 10 |
