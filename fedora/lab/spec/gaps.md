# Gaps: code against spec

Part of [../SPEC.md](../SPEC.md).

Each row is a place where the tree under `lab/` does not yet do what the spec says. Delete a row in the same change that fixes it. Add a row when you find a new difference. An empty table means the code matches the spec.

Rows come from reading the code. Rows 45 to 58 were also checked on the running guests on 2026-12-15. A row marked *app repository* is fixed outside `lab/`.

| # | Code today | Spec requires |
| --- | --- | --- |
| 59 | `lab_proxy_enforce: false`: Squid lets every host through and only logs the ones outside `lab_proxy_allowlist` to `outside.log` | `lab_proxy_enforce: true` from 2026-12-22, with the allowlist filled from a week of `outside.log`. Until then a job on ci-vm reaches the whole internet through the proxy |
