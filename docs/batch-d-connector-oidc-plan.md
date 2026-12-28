# Batch D plan: Dev Spaces Connector on an external-OIDC cluster (evidence for CRW-15054)

Status: **E0 and E1 done** (run 1 on 2026-12-11, run 2 on 2026-12-23); results in
[`docs/evidence/batch-d-connector-oidc/results.md`](evidence/batch-d-connector-oidc/results.md). E2
(prototype) dropped on 2026-12-28: the design is left to engineering. Written 2026-12-10.

## Goal

Give engineering evidence and a working prototype for
[CRW-15054](https://redhat.atlassian.net/browse/CRW-15054) (the Connector can't sign in on clusters
that use external OIDC). We want to answer:

1. **Is sign-in the only blocker?** If the Connector had a valid OIDC token, would everything else
   (workspace list, create and start, connect, Kiro server install, agent) work unchanged?
2. **What happens when the OIDC token expires?** Keycloak access tokens are short-lived, so this tells
   engineering whether the fix needs token refresh, not only sign-in.
3. **Does the preferred fix work?** That fix is option 1 in the feature request: use the local kubeconfig,
   including `exec` credential plugins such as `oc get-token`. We test a patched Connector build end to end.

## Why this is feasible (static read, 2026-12-10)

- Upstream `redhat-developer/devspaces-remote-connector` `main` is 5 commits past the version we
  reviewed (`ff3ab0b`): version bumps, dependency updates and the `LD_LIBRARY_PATH` fix. Nothing about
  OIDC or kubeconfig, and no open upstream issue. OpenVSX nightly pre-releases come from the same code.
- Every cluster call goes through `KubeClientFactory.createConfig(apiUrl, token)`
  (`src/cluster/ClusterSessionManager.ts:64`, `src/commands/remoteCommands.ts:253`,
  `src/commands/workspaceCommands.ts:252,266`, `src/kubernetes/KubeAuthHelper.ts:87`). Token lookup is
  centralized in `KubeAuthHelper.resolveToken`. The token is only used as a bearer token against the
  Kubernetes API.
- The Connector's Kubernetes client, `@kubernetes/client-node`, can already load a kubeconfig with
  `exec` credential plugins.
- On the cluster side, the `oc-cli` OIDC client's tokens are accepted by the API server: the SSH path
  (Batch C) already used them through `oc login --exec-plugin=oc-oidc`.

## Preconditions

- Dan approves Batch D. The cluster coordinator gives a slot; send START and DONE notes.
- **Before asking for the slot:** `devworkspace-webhook-server` is 2/2 in `devspaces-operator`, and a
  test `oc exec` works (the DevWorkspace exec webhook gates every `oc exec` on the cluster).
- Dev Spaces 3.31.5 from Batch B is still installed and unchanged. Other teams may have added labels to
  user namespaces; we don't touch those.
- Desktop: Kiro 1.6.42; `redhat.devspaces-remote-connector` 0.11.1 in the Default profile with
  `enable-proposed-api`. The OIDC kubeconfig from Batch C, mode 600, outside git. CA bundle for
  self-signed clusters (`NODE_EXTRA_CA_CERTS`).
- Connector settings for the test: `devspaces.logLevel: debug`; `devspaces.kiroCopyCredentials: false`
  and `devspaces.syncKiroIDECredentials: false`. That keeps credential copying out of a shared cluster;
  the remote window then signs in to Kiro itself, which works.

## Scope and limits on the cluster

1. Namespace `devspaces-user1-devspaces` only, one workspace at a time, nothing cluster-scoped. No
   changes to the CheCluster, DevWorkspace Operator config or the Keycloak realm (including token
   lifetimes).
2. Desktop credentials stay on the desktop. Short-lived lab tokens only; never Dan's own long-lived
   credentials.
3. Evidence is read-only on the cluster (pod spec, events, logs). Don't read Secrets.
4. If a workspace stays Pending for over 10 minutes, or any exec or port-forward fails with a webhook error,
   stop and tell the coordinator. No retry loops.
5. Roll back at the end: delete the workspace, and confirm the DevWorkspace, PVC, pod and routes are gone.

## Prep (no cluster, before the slot)

| # | Task | Done when |
|---|---|---|
| P1 | Write the E1 seeding helper. Procedure in `private/` (local only), with a dry-run mode and a backup/restore of Kiro's state | Dry run against a copy of the state file shows the expected change; restore puts back a byte-identical file |
| P2 | Build the E2 prototype: behind a setting `devspaces.auth.kubeconfig` (a path, or empty for off), `KubeClientFactory` builds the client with `loadFromFile` (exec plugins included) and checks the server matches the cluster's `apiUrl`. `KubeAuthHelper.resolveToken` and the sign-in command skip the OAuth flow in that mode; the current OAuth behaviour is unchanged when the setting is empty | Upstream unit tests pass plus new tests for the kubeconfig mode; `vsce package` produces a VSIX; diff under about 100 lines |
| P3 | Evidence folder and a log collector for the Connector's output channel and the Kiro logs | Folder exists; collector run on today's logs works |
| P4 | Keep a clean 0.11.1 VSIX to reinstall after E2 | VSIX saved locally |

P2 can be delegated to an opencode worker, with Claude reviewing. The acceptance check is the test run plus the
packaged VSIX.

Prep status (2026-12-11): **P1 done** (local only, tested offline against a copy of the state file with a
fake credential; restore is byte-identical). **P2 not started** (E2 deferred). **P3 done**:
`scripts/collect-kiro-logs.sh` (`test/collect-kiro-logs.bats`) for the desktop logs, plus the existing
`scripts/collect-evidence.sh` for the pod; folder `docs/evidence/batch-d-connector-oidc/`. **P4 done**
(checksum matches OpenVSX).

### What to expect from the stock Connector's token refresh (static read of the 0.11.1 bundle)

- It treats a token as due for refresh from 5 minutes before `expiresAt`, and the background refresh runs
  the same browser OAuth flow as sign-in. With short-lived Keycloak access tokens (likely about 5
  minutes), a valid OIDC token is inside that window from the start, so the Connector will try to refresh
  at once. On OIDC that attempt fails, and we expect it to keep using the stored token until it actually
  expires, possibly with a "Sign in again" warning.
- This alone shows a fix needs more than sign-in: the refresh logic has to cope with short-lived tokens
  (or use the exec plugin's refresh, as in option 1).
- It looks up the username through `user.openshift.io/v1/users/~`, an OpenShift OAuth API that may not
  be served on external-OIDC clusters. E1 will show whether that matters.

## On the cluster

Order: E0, E1, E2, then rollback. About 2–3 hours of slot time, with Dan at Kiro for E1 and E2.

### E0. Baseline (10 min)

- Confirm the C10 failure still reproduces with the unpatched Connector: 404 on
  `/.well-known/oauth-authorization-server`, then a broken IdP URL and a time-out. Save the log.
- Get a fresh OIDC token for `devspaces-user1` (`oc whoami` with the Batch C kubeconfig). Record its
  lifetime from the `exp` claim (decoded locally; the token itself is never saved or printed).

### E1. Token seeding: is sign-in the only blocker? (45–60 min)

With Kiro closed, seed the unpatched Connector with an `oc-cli` OIDC token for the cluster (steps in
`private/`). Start Kiro from a terminal and record each step as pass or fail, with Connector debug
logs:

| Step | Check |
|---|---|
| E1.1 | The sidebar shows the cluster and user namespace as signed in |
| E1.2 | List workspaces (none at first) |
| E1.3 | Create and start a workspace from a Git URL with the default editor |
| E1.4 | **Connect**: a Kiro remote window opens over exec/port-forward |
| E1.5 | Kiro server installs and starts in the pod (`~/.kiro-server`). Watch for the `LD_LIBRARY_PATH` problem (CRW-14596); the Connector path may or may not hit it |
| E1.6 | Terminal in the pod (`uname -n` is the pod), a file edit lands on the PVC, the agent runs code (after its own remote sign-in) |
| E1.7 | **Expiry**: wait past the token's `exp`. Note what breaks (sidebar, new connections, the open session) and what the Connector does (refresh attempt, sign-in prompt, error). Then re-seed and check it recovers |
| E1.8 | Stop and delete the workspace from the Connector sidebar |

Outcome: a table of what works with an OIDC token, and the exact expiry behaviour. If anything other
than sign-in fails, those failures widen the fix and go into the CRW-15054 comment.

### E2. Prototype fix: kubeconfig with an exec plugin (45–60 min)

Install the P2 VSIX. Point `devspaces.auth.kubeconfig` at the Batch C OIDC kubeconfig, and start Kiro from a
terminal with `oc` on `PATH`. Run the E1.1–E1.8 checks again, plus:

| Step | Check |
|---|---|
| E2.1 | No Connector OAuth flow runs; the client authenticates through `oc get-token` |
| E2.2 | **Refresh**: run past the token's `exp`. The exec plugin renews it and nothing breaks |
| E2.3 | Expired refresh session: if the exec plugin needs a browser sign-in, see whether it appears and the Connector recovers |
| E2.4 | Regression: with the setting empty, the normal OAuth path is unchanged. That can't be tested on this cluster; the unit tests cover it |

Afterwards, reinstall the clean 0.11.1 VSIX (P4).

### Rollback (10 min)

Delete any remaining workspace; confirm no DevWorkspace, PVC, pod or route is left in
`devspaces-user1-devspaces`; restore Kiro's state from the P1 backup; send the coordinator the DONE note.

## Deliverables

- Evidence in `docs/evidence/batch-d-connector-oidc/`: logs and results tables. Scan before committing:
  no tokens, no lab hostnames, no restricted detail.
- A short write-up in `docs/phase3-test-plan.md` (C10–C18 on OIDC with the prototype) and `docs/findings.md`.
- A CRW-15054 comment for Dan to review, drafted outside git and posted only with his OK. It covers
  E1 (only sign-in is missing, or the list of other failures), the expiry behaviour, and the E2 result.
- The prototype diff. An upstream pull request is Dan's decision.

## Open questions

- Does the Connector run its own pre-checks that need the OpenShift OAuth server (user lookup, project
  list)? E1 will show this.
- How long do the realm's access tokens and refresh sessions last? The realm's settings are read-only
  for us, so measure from the tokens.
- Does a Connector-started workspace hit CRW-14596? If so, apply the same `unset LD_LIBRARY_PATH`
  workaround and note it.
