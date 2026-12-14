# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Found by reading the code on 2026-12-13. Rows 19 and 20 were checked on the host; nothing else here was checked on running guests.

| # | Code today | Spec requires | Phase |
| --- | --- | --- | --- |
| 19 | Host `k3s`, the registry, its UI, and both Compose units were removed by hand. `/var/lib/docker-registry` (125 GiB) is still on disk. The host play still installs `/etc/systemd/system/k3s.service.d/lab-forward.conf`, and that file is still on the host. | No k3s drop-in: the host play removes it. Registry data deleted. | 10 |
| 20 | The README does not mark `27_k3s.sh`, `28_registry.sh`, and the hostkit home-cluster path deprecated. | Marked deprecated | 10 |
| 21 | No ci-vm in `guests.tsv` or the preflight. apps-vm accepts 22 and 6443 from infra-vm. Caddy has no rule for ci-vm. No ci-vm nftables. | ci-vm defined; apps-vm accepts 22 and 6443 from ci-vm; ci-vm firewall as in network-security.md | 19 |
| 22 | The Act Runner runs privileged with Docker-in-Docker on infra-vm and mounts the `lab-ci` kubeconfig into every job. No ci play. | Two rootless runners and rootless BuildKit on ci-vm; no runner on infra-vm | 20 |
| 23 | One ServiceAccount `lab-ci` serves staging and prod. The app workflow creates the pull secret from `REGISTRY_TOKEN`, a token that can push. | `ci-staging` and `ci-prod`, repository kubeconfig secrets, user `pull`, pull secret from the apps play, `REGISTRY_TOKEN` rotated once | 21 |
| 24 | Workflows of the other `lab` repositories (`parsing-platform`, the Compose apps, the publish workflows) run on `ubuntu-latest` and read deploy or publish secrets there. | Jobs that read a secret run on `lab-release`, the rest on `lab-check` | 21 |
| 25 | No branch protection in app repositories and no package cleanup rule in Gitea. | As in registries-auth.md | 22 |
| 26 | `verify.yml` knows nothing of ci-vm, its runners, or the CI ServiceAccounts. | Checks listed in SPEC.md Acceptance | 23 |
