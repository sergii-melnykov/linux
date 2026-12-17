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
- infra-vm beyond the four HTTPS names and the proxy port,
- the internet outside the proxy allowlist.

## Host firewall

Applies to traffic that enters the host from `virbr-lab`.

| From | To | Rule |
| --- | --- | --- |
| lab | internet | accept |
| lab | `192.168.130.0/24` | accept (guest to guest stays on the bridge) |
| lab | any other RFC1918, link-local, or `100.64.0.0/10` address | drop |
| lab | the host itself | accept DNS and DHCP only |
| host | lab | accept |
| `docker0` (devcontainers) | lab | accept |
| Minikube node and its pods (`192.168.49.0/24`) | infra-vm `192.168.130.10`, tcp/443 | accept (dev images are built in the node and pull from zot, npm, cargo) |
| Minikube node and its pods | the rest of the lab | reject |

`lab-allow-forward.sh` owns the FORWARD part and stays idempotent. The libvirt hook and unit `lab-forward.service` re-apply it. `melnykov` uses user-mode NAT and is not on this path.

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

A Pod reaches the guest itself on 6443 (the API) and 10250 (the kubelet, for metrics-server). Port 22 of the guest is dropped for traffic from `cni0`.

Outbound from Pods and containers:

- to infra-vm: TCP 443 only,
- to the host: DNS only; to other private ranges: dropped,
- from a Compose container to the Pod and Service CIDRs (`10.42.0.0/16`, `10.43.0.0/16`) and to ports of the guest itself: dropped. Traefik to Compose ports 9001 and 9002 stays open,
- to the internet: accept.

Outbound from user `cloudflared`: loopback ports 80, 9001, and 9002, DNS, and the internet. Every private range is dropped for that user, the lab network included, so a dashboard route cannot publish Gitea, a registry, or the k3s API.

## infra-vm

nftables on the guest, table `lab_infra`, installed by the infra play.

| Port | Allowed source |
| --- | --- |
| 22 | host `192.168.130.1` |
| 443 | host, apps-vm, ci-vm |
| 3128 | ci-vm |

Everything else inbound is dropped, port 80 included.

- Caddy refuses source `192.168.130.20` on `npm.lab.local` and `cargo.lab.local`. apps-vm needs only `git.lab.local` and `zot.lab.local`. ci-vm reaches all four names.
- No runner and no Docker-in-Docker on infra-vm.
- Compose services are not published on the guest address. Caddy publishes 443 and Squid publishes 3128, nothing else.
- Gitea registration is closed. Zot refuses every push.

## k3s

- Each namespace in `lab_k3s_apps` enforces Pod Security `baseline`.
- Each gets a NetworkPolicy: ingress only from Traefik, from the same namespace, and from the CloudNativePG operator in `cnpg-system`. Staging of one app cannot reach prod of another.
- CI uses ServiceAccount `ci-staging` in `<app>-staging` and `ci-prod` in `<app>`, `admin` only in that one namespace. A staging token cannot touch prod. Neither can create namespaces or touch `kube-system`. The k3s admin file never leaves apps-vm except to the host user.
- The pull secret in app namespaces holds the token of Gitea user `pull`, which reads packages and writes nothing.
- Each app namespace holds Traefik Middleware `lab-host-only`, written by the apps play: an `ipAllowList` with `192.168.130.1`. A chart sets it on every Ingress that has only sslip hosts (admin, docs, sandbox, dbgate, minio), with annotation `traefik.ingress.kubernetes.io/router.middlewares: <namespace>-lab-host-only@kubernetescrd`. A Pod that asks Traefik for such a host gets 403. Traefik does not allow cross-namespace references.
- IngressRoute `lab-probe` in the staging namespace of the first app in `lab_k3s_apps` is the probe of `verify.yml`. Its host is `lab-probe.192.168.130.20.sslip.io`, it carries `lab-host-only`, and it has no backend (`noop@internal`): the host gets 418, a Pod gets 403. An Ingress of a chart that names the Middleware is probed from a Pod too.
- The Traefik Service has `externalTrafficPolicy: Local`, so Traefik sees the host address and not a node address.
- Each app namespace has a ResourceQuota on `requests.memory`, set per namespace in `lab_k3s_quota`. A staging release cannot request the memory of prod or of the Compose apps. Memory limits have no quota: the charts set limits above the size of the guest. A LimitRange gives a request of 64Mi to a container that has none, because the quota refuses a Pod without a request. It sets no limit.
- Accepted risk: the tokens of `ci-staging` and `ci-prod` are ServiceAccount token Secrets with no expiry. Each is limited to one namespace and reaches the API only from ci-vm as user `release`. Rotation is deleting the Secret and running the onboard play (`playbooks/apps/onboard.yml`), which writes the new kubeconfig under the fingerprint rule.

## ci-vm

nftables on the guest, installed by the ci play.

- Inbound: 22 from the host only. Everything else is dropped. The BuildKit port answers only the guest itself.
- Outbound to infra-vm: TCP 443.
- Outbound to apps-vm: TCP 6443 and 22, for user `release` only.
- Outbound to the host and to other private ranges: dropped.
- Outbound to the internet: dropped for users `check`, `release`, and `buildkit`. They reach it only through the proxy, see [Egress proxy](#egress-proxy). Root keeps direct access for apt and the play's downloads.

## Egress proxy

Squid on infra-vm, a Compose service that publishes port 3128. Only ci-vm may connect.

- Jobs, their rootless dockerd, the runners, and BuildKit get `HTTP_PROXY`, `HTTPS_PROXY`, and `NO_PROXY=localhost,127.0.0.1,.lab.local,192.168.130.0/24` from the ci play, in upper and lower case. A `RUN` step of an image build sees the proxy only when the bake file passes it as build arguments. A tool that ignores the variables fails, because nftables drops its direct connection.
- Squid does not open TLS. It decides on the host name of the `CONNECT` request and on the URL of plain HTTP. It serves ports 80 and 443 only, and it refuses every private address, so it is no path into the lab.
- It caches plain HTTP only: the Debian and Alpine package repositories. npm, crates, and images are cached by Verdaccio, Kellnr, and Zot. Other HTTPS traffic is filtered and not cached.
- A job and an image build take what a lab mirror serves from the mirror, not through the proxy: npm packages from Verdaccio (`yarn.lock` names `npm.lab.local`), crates from Kellnr, base images and OCI Helm charts from Zot. The allowlist names in full each host that has no mirror: Prisma engines, the Go module proxy, a tarball dependency, two classic Helm repositories, and the downloads of the PHP image. `buf.build` is not on it: the AsyncAPI builder runs buf with local generators.
- `lab_proxy_allowlist` in `ansible/group_vars/all` lists the allowed domains, one list for all three users. `lab_proxy_enforce: false` lets every host through and writes the hosts outside the list to `outside.log` in the Squid log volume; `true` refuses a host outside the list. The lab starts with `false`. After a week of CI the list is filled from the Squid access log and the value becomes `true`.
- Pods and Compose containers on apps-vm do not use the proxy.

## All guests

- SSH by key only (`ssh_pwauth: false`, locked password).
- `unattended-upgrades` for Debian security updates, with an automatic reboot at 04:30 when an upgrade needs one.
- Passwordless sudo stays for the Ansible user.

## Public tunnel

`cloudflared` on apps-vm: a systemd unit of system user `cloudflared`, token mode. The token comes from the vault and lives in `/etc/lab/tunnel/token`, mode `0600`, owned by that user. Ansible checks the fingerprint of the Cloudflare apt key, installs the package at the version in `lab_cloudflared_version`, and writes the unit. It does not call `hostkit` or the Cloudflare API.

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
