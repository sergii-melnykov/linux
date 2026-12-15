# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Rows come from reading the code. Rows 45 to 58 were also checked on the running guests on 2026-12-15. A row marked *app repository* is fixed outside `lab/`.

| # | Code today | Spec requires |
| --- | --- | --- |
| 36 | app-skeleton prod is configured but not deployed: `values-prod.yaml` and the `PROD_*` secrets exist (stub keys for Stripe, Together, OpenRouter, Tavily), `ci.yml` checks staging and prod values. apps-vm (12 GiB) has no room for a second app-skeleton; namespace `app-skeleton` is empty | `prod.yml` has deployed a sha, with real external keys |
| 60 | `lab-ci.nft.j2` drops direct internet traffic of users `check` and `release` only; `buildkit` keeps it until every app image has been built once with the proxy build arguments of its bake file | The drop covers `buildkit` too ([network-security.md](network-security.md#egress-proxy)) |
