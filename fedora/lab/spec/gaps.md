# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Found by reading the code on 2026-12-13; rows 27–35 on 2026-12-14; rows 36–40 on 2026-12-15. Nothing here was checked on running guests.

| # | Code today | Spec requires | Phase |
| --- | --- | --- | --- |
| 36 | app-skeleton prod is configured but not deployed: `values-prod.yaml` and the `PROD_*` secrets exist (stub keys for Stripe, Together, OpenRouter, Tavily), `ci.yml` checks staging and prod values. apps-vm (11 GiB) has no room for a second app-skeleton; namespace `app-skeleton` is empty | `prod.yml` has deployed a sha, with real external keys | 21 |
