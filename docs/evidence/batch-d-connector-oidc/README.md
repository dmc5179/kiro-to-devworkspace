# Batch D evidence: Dev Spaces Connector on an external-OIDC cluster

Plan: [`docs/batch-d-connector-oidc-plan.md`](../../batch-d-connector-oidc-plan.md). Scope of the first
slot: E0 (baseline) and E1 (stock Connector with an OIDC token); E2 (prototype) deferred.

Expected contents, one folder per step:

| Folder | Source |
|---|---|
| `e0-baseline/` | `scripts/collect-kiro-logs.sh` after the failed sign-in |
| `e1-*/kiro-logs/` | `scripts/collect-kiro-logs.sh` (desktop logs, redacted) |
| `e1-*/pod/` | `scripts/collect-evidence.sh` (workspace pod, events, sshd/Kiro server state) |
| `results.md` | Pass/fail per step E1.1–E1.8, token lifetime, expiry behaviour |

Before committing: no tokens, no lab hostnames, no restricted detail (run the collector with a
`--host-map` from a gitignored `*.local` file, then `git grep` the staged files).
