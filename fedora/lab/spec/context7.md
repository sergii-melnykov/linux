# When implementing, use Context7

Part of [../SPEC.md](../SPEC.md).

Call Context7 before writing non-trivial configuration. Do not trust training-data flags for these products.

1. Call `resolve-library-id` with the library name and a query for the single concept you are about to configure.
2. Call `query-docs` once per concept. Do not ask for the whole stack in one query.
3. In the session summary, name the `libraryId` and the behavior you took from the docs.
4. If resolve returns no real match, read the upstream docs and pin a version. Do not invent flags. Kellnr was in this state when the spec was written.

| Component | Resolve as | Preferred library ID if still valid | Typical query |
| --- | --- | --- | --- |
| Caddy reverse proxy and file TLS | Caddy, Caddyfile | `/websites/caddyserver_caddyfile`, `/caddyserver/website` | file certificates, reverse_proxy, `remote_ip` matcher |
| Caddy in Docker | Caddy Docker | `/caddyserver/caddy-docker` | mount Caddyfile and certs |
| Gitea and Packages | Gitea | `/websites/gitea` or `/go-gitea/gitea` | enable Docker and Helm packages, app.ini |
| Act Runner | Gitea Runner | `/git_gitea_com/gitea_runner` | Docker executor, registration token |
| Verdaccio | Verdaccio | `/websites/verdaccio` or `/verdaccio/verdaccio` | uplinks, publish, auth plugin |
| Kellnr | Kellnr | resolve at implementation time | sparse index, crates.io proxy, publish |
| Zot | Zot | `/project-zot/zot` | pull-through mirror, config |
| k3s | K3s | `/k3s-io/docs` | registries.yaml, Traefik, NetworkPolicy controller |
| rclone to R2 | Rclone, Cloudflare R2 | `/rclone/rclone` plus a Cloudflare R2 resolve | S3 provider Cloudflare, bucket-scoped token |
| Docker Compose | Docker Compose | resolve at implementation time | volumes, healthcheck |
| libvirt on the Fedora host | community.libvirt 2.4.0 | docs.ansible.com (Context7 has no collection index) | virt_net modify, virt define, virt get_xml |
| Host and guest firewall | firewalld, nftables, ansible.posix | resolve at implementation time | firewalld policy, nftables forward chain |
| mkcert | mkcert | resolve at implementation time | CAROOT, multi-SAN certificate |
| Ansible plays | Ansible | resolve at implementation time | import_playbook, ansible-vault, uri, assert, systemd timer |
| cloudflared on apps-vm | cloudflared | resolve at implementation time | token service install, HTTP origin to localhost |
| CloudNativePG operator | CloudNativePG | resolve at implementation time | operator install, Cluster instances |

Preferred IDs were resolved while writing the first spec. Re-resolve when a call fails or the docs look stale.
