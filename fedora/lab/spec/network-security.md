# Network security

Part of [../SPEC.md](../SPEC.md).

## Threat model

`nadom` (OpenCart 2.3, PHP 7.4), `notebook`, and some staging apps are public. Assume one of them is compromised and the attacker runs code in a container or a Pod on apps-vm. The attacker must not reach:

- the home LAN or the Fedora host,
- `melnykov`,
- private npm packages and crates,
- the Gitea admin, the k3s admin kubeconfig, or another app's namespace.

The attacker can still reach the internet, public images in Zot, and whatever the compromised app itself holds. That is accepted.

Also assume a third-party npm or Cargo package runs code in a `lab-check` job or in a build step on ci-vm. It must not reach:

- the release runner, its later jobs, or their secrets,
- the deploy credentials of any app namespace,
- infra-vm beyond the four HTTPS names.

## Host firewall

Applies to traffic that enters the host from `virbr-lab`.

| From | To | Rule |
| --- | --- | --- |
| lab | internet | accept |
| lab | `192.168.130.0/24` | accept (guest to guest stays on the bridge) |
| lab | any other RFC1918 or link-local address | drop |
| lab | the host itself | accept DNS and DHCP only |
| host | lab | accept |
| `docker0` (devcontainers) | lab | accept |

`lab-allow-forward.sh` owns the FORWARD part and stays idempotent. The libvirt hook and the k3s drop-in re-apply it. `melnykov` uses user-mode NAT and is not on this path.

## apps-vm firewall

nftables on the guest, installed by the apps play.

Inbound:

| Port | Allowed source |
| --- | --- |
| 22 | host `192.168.130.1`, ci-vm |
| 80, 443 | host |
| 6443 | host, ci-vm |
| 9001, 9002 | the guest itself and the Pod CIDR (Traefik reaches Compose) |

Everything else inbound is dropped. `cloudflared` dials out and needs no inbound port.

Outbound from Pods and containers:

- to infra-vm: TCP 443 only,
- to the host: DNS only; to other private ranges: dropped,
- from a Compose container to the Pod and Service CIDRs (`10.42.0.0/16`, `10.43.0.0/16`) and to ports of the guest itself: dropped. Traefik to Compose ports 9001 and 9002 stays open,
- to the internet: accept.

## infra-vm

- Caddy refuses source `192.168.130.20` on `npm.lab.local` and `cargo.lab.local`. apps-vm needs only `git.lab.local` and `zot.lab.local`. ci-vm reaches all four names.
- No runner and no Docker-in-Docker on infra-vm.
- Compose services are not published on the guest address. Only Caddy listens on 443.
- Gitea registration is closed. Zot refuses every push.

## k3s

- Each namespace in `lab_k3s_apps` enforces Pod Security `baseline`.
- Each gets a NetworkPolicy: ingress only from Traefik, from the same namespace, and from the CloudNativePG operator in `cnpg-system`. Staging of one app cannot reach prod of another.
- CI uses ServiceAccount `ci-staging` in `<app>-staging` and `ci-prod` in `<app>`, `admin` only in that one namespace. A staging token cannot touch prod. Neither can create namespaces or touch `kube-system`. The k3s admin file never leaves apps-vm except to the host user.
- The pull secret in app namespaces holds the token of Gitea user `pull`, which reads packages and writes nothing.
- Accepted risk: the tokens of `ci-staging` and `ci-prod` are ServiceAccount token Secrets with no expiry. Each is limited to one namespace and reaches the API only from ci-vm as user `release`. Rotation is deleting the Secret and running the apps play, which writes the new kubeconfig under the fingerprint rule.

## ci-vm

nftables on the guest, installed by the ci play.

- Inbound: 22 from the host only. Everything else is dropped. The BuildKit port answers only the guest itself.
- Outbound to infra-vm: TCP 443.
- Outbound to apps-vm: TCP 6443 and 22, for user `release` only.
- Outbound to the host and to other private ranges: dropped. To the internet: accept.

## All guests

- SSH by key only (`ssh_pwauth: false`, locked password).
- `unattended-upgrades` for Debian security updates.
- Passwordless sudo stays for the Ansible user.

## Public tunnel

`cloudflared` on apps-vm: a systemd unit, token mode. The token comes from the vault and lives in `/etc/lab/tunnel/token`, mode `0600`. Ansible installs the package and the unit. It does not call `hostkit` or the Cloudflare API.

Dashboard routes, set once by hand:

| Hostname | Origin |
| --- | --- |
| `housemaster.od.ua` | `http://127.0.0.1:9002` |
| `notebook.me1a.fyi` | `http://127.0.0.1:9001` |
| `<app>.me1a.fyi` | `http://127.0.0.1:80` (Traefik), one route per public prod app |
| `staging-<app>.me1a.fyi` | `http://127.0.0.1:80` (Traefik), one route per public staging app |

- Public app hosts are flat names, one label under `me1a.fyi`, one dashboard route each. The free Cloudflare Universal certificate covers only `me1a.fyi` and `*.me1a.fyi`, so no multi-level or wildcard route is used. A new public app adds its routes by hand.
- Cloudflare terminates TLS. Traefik receives HTTP and answers 404 when no Ingress rule matches.
- Only the customer client and its API belong on these routes. Do not add admin, docs, sandbox, dbgate, or any sslip.io name. Delete a dashboard hostname that publishes those roles.
- Do not put `*.lab.local`, Gitea, the registries, or the k3s API on the tunnel.
- **Cloudflare Access** covers every `staging-<app>.me1a.fyi` host: list each in the staging Access application. A public staging app is an explicit bypass policy for that one hostname. `/admin` of `housemaster.od.ua` is behind Access too. The notebook route serves no database tool.
- Compose publishes `127.0.0.1:9002` and `127.0.0.1:9001` for the tunnel, and `192.168.130.20:9002` and `:9001` for Traefik.
- When both Compose public URLs answer from the guest, delete those two hostnames from the host tunnel. Leave the host `cloudflared` unit running while it serves other names.
