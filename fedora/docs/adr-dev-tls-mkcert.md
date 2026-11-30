# ADR: Dev TLS — mkcert CA + cert-manager (Minikube)

## Status

Accepted (local dev)

## Context

- Hostnames: **sslip.io** from Minikube ingress IP (`dev-sslip.sh`).
- Ingress TLS was **SelfSigned** (`dev-selfsigned`) → browser warnings; Node on the host needed `*_INSECURE_TLS` flags.

## Decision

1. Keep **sslip.io** for DNS.
2. Install **mkcert** on the host (`scripts/setup/26_mkcert.sh`).
3. On `cluster:ensure`, sync mkcert **root** into `Secret/dev-mkcert-ca` and install ClusterIssuer **`dev-mkcert`** (`spec.ca`).
4. Install **trust-manager** + Bundle **`dev-mkcert-trust`** (mkcert root + default public CAs) into workload namespaces.
5. Keep **`dev-selfsigned`** as fallback when mkcert is missing (`DEV_TLS_MODE=selfsigned`).

## Consequences

- Browsers trust dev HTTPS after `mkcert -install`.
- Repos default `DEV_CLUSTER_ISSUER=dev-mkcert` (Tilt / Helm).
- Pod-to-pod HTTPS to ingress may still need `CONTENT_SERVICE_INSECURE_TLS` until workloads mount `dev-mkcert-trust` — follow-up.

## Not in scope

- Let's Encrypt on Minikube, public tunnels, prod ACME.