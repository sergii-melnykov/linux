# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Found by reading the code on 2026-12-13. Nothing here was checked on running guests.

| # | Code today | Spec requires | Phase |
| --- | --- | --- | --- |
| 4 | `rclone.conf` and the tunnel token are read from `~/.local/share/lab/rebuild-secrets`. A missing file prints a message and the play goes on. | `ansible-vault` file, password asked at run time, failure when a value is missing ([host.md](host.md#secrets)) | 12 |
| 5 | Compose env files and `app-images.tar` are read from the same host cache. `push-app-images.py` loads and pushes the archive. | No host cache. A Compose project starts only when its images exist ([ci-deploy.md](ci-deploy.md#compose-apps)) | 12 |
| 6 | Role `backup` runs on both guests. It uploads the Gitea, Verdaccio, Kellnr, and Zot volumes, the k3s `state.db`, and `k3s/storage`. | Role only in the apps play, three artifacts ([backup.md](backup.md)) | 13 |
| 7 | No SQL dump of nadom or notebook and no copy of volume `nadom-image` reaches R2. | `notebook.sql.gz`, `nadom.sql.gz`, `nadom-image.tar` | 13 |
| 8 | The infra play installs `awscli` and applies the R2 lifecycle rule. | Lifecycle is a dashboard setting | 13 |
| 9 | `allow-forward.sh` accepts every packet from `virbr-lab`. | Home LAN and the host are closed to the lab ([network-security.md](network-security.md#host-firewall)) | 14 |
| 10 | apps-vm has no firewall. | nftables by the port table ([network-security.md](network-security.md#apps-vm-firewall)) | 14 |
| 11 | Caddy serves `npm.lab.local` and `cargo.lab.local` to any source. | Refuse `192.168.130.20` | 14 |
| 12 | App namespaces have no NetworkPolicy. | Ingress only from Traefik and the same namespace | 15 |
| 13 | `unattended-upgrades` is not installed on the guests. | Installed on both | 15 |
| 14 | Acceptance is `lab/verify.sh`. It checks R2 for infra and apps, and has no `melnykov`, isolation, or `not deployed` case. | `playbooks/verify.yml` ([../SPEC.md](../SPEC.md#acceptance)) | 16 |
| 15 | `lab/checks/` holds 13 shell scripts. | Deleted | 16 |
| 16 | The docker-to-lab firewalld policy is a `shell` task with `firewall-cmd`. `ansible.posix` is not in `requirements.yml`. | `ansible.posix.firewalld` | 16 |
| 17 | The README tells the reader to place `rclone.conf` and the token on the guests by hand and to run `verify.sh`. | One command, vault, the new backup scope | 17 |
| 18 | Host `k3s`, `docker-registry`, `docker-registry-ui`, `master-nadom.service`, and `notebook.service` still run. No `host/cutover.yml`. | Stopped by an explicit cutover play | 10 |
| 19 | apps-vm logs Docker in to `git.lab.local` with the Gitea admin token. | Registry user `ci`; no admin credential on a guest with public apps ([ci-deploy.md](ci-deploy.md#compose-apps), [network-security.md](network-security.md#threat-model)) | 12 |
| 20 | `docker-compose up` for nadom and notebook runs in role `tunnel`, without an image check. | The Compose role starts a project only when its images exist ([ci-deploy.md](ci-deploy.md#compose-apps)) | 12 |
