# Overview diagrams

Part of [../SPEC.md](../SPEC.md). Three views, from high level to low level. The text in the other spec files is the source of truth; fix a diagram when it disagrees.

## 1. Topology

Who lives where and who may talk to whom. Rules: [network-security.md](network-security.md).

```mermaid
flowchart TB
    internet((Internet))
    cf[Cloudflare Tunnel + Access]
    lan[Home LAN]

    subgraph host["Fedora 44 host - 192.168.130.1"]
        dev["git / pnpm / cargo / docker / helm"]
        ansible["ansible-playbook site.yml"]
        guard["nft lab_guard + /etc/hosts + mkcert CA"]
        melnykov["melnykov VM - never touched"]
    end

    subgraph labnet["libvirt NAT network lab - 192.168.130.0/24"]
        subgraph infra["infra-vm .10"]
            caddy["Caddy :443"]
            gitea["Gitea + PostgreSQL"]
            verdaccio[Verdaccio]
            kellnr[Kellnr]
            zot["Zot pull-through cache"]
            squid["Squid :3128"]
        end
        subgraph ci["ci-vm .30"]
            check["runner lab-check - no secrets"]
            release["runner lab-release - secrets"]
            buildkit["rootless BuildKit - mTLS"]
        end
        subgraph apps["apps-vm .20"]
            k3s["k3s + Traefik"]
            compose["Compose: nadom, notebook"]
            cloudflared[cloudflared]
        end
    end

    ansible -- SSH --> infra & ci & apps
    dev -- "HTTPS *.lab.local" --> caddy
    caddy --> gitea & verdaccio & kellnr & zot
    ci -- "443, all four names" --> caddy
    ci -- "3128" --> squid --> internet
    apps -- "443, git + zot only" --> caddy
    release -- "6443 helm / 22 deploy" --> apps
    internet --> cf --> cloudflared
    cloudflared -- "127.0.0.1:80" --> k3s
    cloudflared -- "127.0.0.1:9001/9002" --> compose
    labnet -. dropped .-> lan
```

## 2. The single run

Order of `ansible/playbooks/site.yml`. Details: [host.md](host.md).

```mermaid
flowchart TD
    start(["ansible-playbook playbooks/site.yml -K --ask-vault-pass"])
    pre["Preflight: vault filled, snapshot melnykov XML + state"]
    libvirt["host/libvirt.yml: network lab, pool lab-images, Debian 12 image, 3 domains, FORWARD hook"]
    up["host/up.yml: start guests"]
    mkcert["host/mkcert.yml: /etc/hosts block, mkcert certs"]

    subgraph infraplay["infra/main.yml"]
        i1["guest_agent, tls, upgrades, firewall lab_infra"]
        i2["gitea, caddy, squid, verdaccio, kellnr, zot"]
        i3["hostaccess: users, tokens, org secrets, host client files, branch protection"]
        i1 --> i2 --> i3
    end

    subgraph ciplay["ci/main.yml"]
        c1["guest_agent, upgrades, ci_base, firewall lab_ci"]
        c2["buildkit, ci_runners: register to org lab"]
        c1 --> c2
    end

    subgraph appsplay["apps/main.yml"]
        a1["guest_agent, tls, upgrades, firewall lab_guest"]
        a2["k3s: registries.yaml, CNPG operator, per-app namespaces, SAs, KUBECONFIG_* secrets"]
        a3["compose: start a project only if APP_TAG images exist in Gitea"]
        a4["tunnel: cloudflared unit + token"]
        a1 --> a2 --> a3 --> a4
    end

    verify["verify.yml: names, HTTPS, node Ready, firewalls, isolation probes, runners online, melnykov unchanged"]

    start --> pre --> libvirt --> up --> mkcert --> infraplay --> ciplay --> appsplay --> verify
```

## 3. k3s app: push to prod

Details: [ci-deploy.md](ci-deploy.md#k3s-app-deploy).

```mermaid
sequenceDiagram
    autonumber
    actor Dev
    participant G as Gitea (git.lab.local)
    participant C as lab-check runner
    participant R as lab-release runner
    participant B as BuildKit
    participant S as Squid
    participant K as k3s API (apps-vm:6443)
    participant T as Traefik / Pods

    Dev->>G: push feature branch
    G->>C: ci.yml (no secrets)
    C->>S: deps via proxy, npm/cargo via Verdaccio/Kellnr
    C-->>G: lint, tests, helm template, gitleaks

    Dev->>G: merge to staging
    G->>R: staging.yml (REGISTRY_TOKEN, KUBECONFIG_STAGING)
    R->>B: bake over mTLS
    B->>G: push lab/<image>:<git sha>
    R->>K: helm upgrade --atomic in <app>-staging (SA ci-staging)
    K->>G: kubelet pulls image with pull secret gitea
    K->>T: staging-<app>.me1a.fyi + sslip hosts

    Dev->>G: workflow_dispatch prod.yml (sha, confirm)
    G->>R: checks: ancestor of staging, images exist, sha runs in staging
    R->>K: helm upgrade --atomic in <app> (SA ci-prod), no build
    R->>G: fast-forward main to sha
```

The Compose apps (`nadom`, `notebook`) differ at the deploy step: `deploy.yml` on `lab-release` does SSH `deploy@192.168.130.20`, the forced command runs `lab-compose-deploy <project>` with the sha, and that runs `docker-compose pull` and `up -d`.
