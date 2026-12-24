# Batch D results: stock Connector on external OIDC (runs 1 and 2)

Cluster: OpenShift 4.22.18, external OIDC (Keycloak), Dev Spaces 3.31.5. Desktop: Kiro 1.6.42,
`redhat.devspaces-remote-connector` 0.11.1, `devspaces.kiroCopyCredentials: false`. Run 1: 2026-12-12
02:28–02:43 UTC (stopped early). Run 2: 2026-12-23 22:29 to 2026-12-24 00:05 UTC. Times below are UTC.

Method for E1: the unmodified Connector was given a valid `oc-cli` OIDC access token (about 5 minutes
lifetime) for `devspaces-user1`, as if sign-in had worked. From run 1 round 2 on, the Connector's stored
expiry was set 5 minutes past the real one, so its refresh window (below) started only at the real expiry.
Workspace: devfile sample `devfile-sample-python-basic` (parent stack `python` 2.1.0, image
`ubi9/python-39`), default editor.

| Step | Result | Evidence |
|---|---|---|
| E0 baseline | **Fails as reported in CRW-15054.** 404 on `/.well-known/oauth-authorization-server`; fallback keeps only the Keycloak host and opens `<keycloak>/oauth/authorize?client_id=openshift-cli-client…`, which is a 404 | `e0-baseline/kiro-logs/` |
| E1.1 signed in | **Pass, after a 120 s stall** (run 1 round 1). With a real 5-minute token the Connector considers it due for refresh at once, runs its "silent" refresh (the browser OAuth flow; a Keycloak 404 page opens), waits 120 s for a callback, then falls back to the stored token | `e1-round1/kiro-logs/` 02:32:54 → 02:34:54 |
| E1.2 list | **Pass.** Cluster found via ConsoleLink, namespace resolved for the user, 0 workspaces listed (behind the same 120 s stall in round 1; immediate with the padded expiry) | both runs |
| E1.3 create | **Pass, but done by the dashboard, not the Connector.** "Create from Git URL" opens `<dashboard>/dashboard/#/load-factory?url=…` in the browser; the dashboard creates the workspace with the browser's session. If the browser was not yet signed in to the dashboard, the first attempt lands on the dashboard home page and creates nothing (the `#/load-factory` fragment is lost in the sign-in redirect); the second attempt works. In run 2 the workspace was created from the dashboard directly | run 1: DevWorkspace created 02:38:08 with dashboard annotations |
| E1.4 connect | **Pass** (run 1 and three times in run 2). Remote window `devspaces+python@rhoai` resolves in about 14 s over the Connector's Kubernetes exec transport (no SSH) | `e1-round2/kiro-logs/` 02:39:38 → 02:39:53; `run2/` |
| E1.5 Kiro server | **Pass, after raising the container memory.** `~/.kiro-server` starts in the `py` container (uid 1001080000; `LD_LIBRARY_PATH` unset, no CRW-14596 problem on this path). With the sample's default limit (1280 MiB including the editor's share) the container was **OOMKilled twice** in run 2 (23:21:57 and 23:24:59) once the Kiro server and agent were active, dropping the session ("Your workspace is not connected"). With the `py` limit raised to 4 GiB (5 GiB with the editor) it ran without restarts at about 1071 MiB | `run2/`; pod status at 23:48 |
| E1.6 terminal, file, agent | **Pass** (run 2, 23:53–23:54). Remote terminal: `uname -n` = the pod, uid 1001080000, `/projects/batch-d.txt` written to the PVC. Agent (after its own sign-in in the remote window): created `/home/user/hello.py` (`print("Hello from Batch D")`), which prints "Hello from Batch D" when run in the pod. Note: this image sets `HOME=/opt/app-root/src`, but Dev Spaces mounts the persistent home at `/home/user`, so `~` is not persistent (a file written to `~` was lost with an OOM restart) | `run2/`, pod checks 23:55 |
| E1.7 expiry | **Open connections survive; new calls fail; recovery works with a new token.** After the token expired (23:56:47): the open remote terminal and the agent kept working. New API calls got 401 within 10 s (workspace refresh 23:56:57, "Token expired… prompting re-auth"; `queryWorkspacePhase` 401 every 3 s from 23:58:54). A window reload at 00:01 needed a new connection: "Token expired, triggering browser sign-in" opened the broken Keycloak URL and the reconnect hung. With a fresh token, Kiro reconnected to the existing workspace on start (00:03) | `run2/kiro-logs-20261223T185238/`, `run2/kiro-logs-20261223T190301/` |
| E1.8 stop, delete | **Pass** (run 2, 00:04–00:05). Stop and Delete from the Connector sidebar with a valid token; DevWorkspace, pod and PVC removed | cluster listing 00:05 |

Run 1's E1.7 note ("the session does not survive expiry", remote window error at 02:41:40) is superseded:
run 1 used the same 1280 MiB container, so that break was probably an OOM kill too (not verified; the pod
was deleted).

## What this means for the fix (CRW-15054 / CRW-15075)

1. **Sign-in is the main blocker, but not the only one.** With a token, listing, namespace discovery,
   connect, the Kiro server, terminal, agent, stop and delete all worked unchanged.
2. **Token refresh is required.** Open connections survive expiry, but every new API call fails, and any
   reconnect (window reload, network blip, idle restart) falls into the broken browser sign-in. With 5-minute
   access tokens, a fix has to refresh (refresh token, or the kubeconfig exec plugin as in option 1).
3. **The refresh window must fit short tokens.** The stock Connector treats a token as due for refresh 5
   minutes before expiry, so a 5-minute token is due at issue time; every sidebar action then blocks for 120 s
   on a refresh attempt.
4. **Workspace creation depends on a separate browser session** to the dashboard, and the first attempt
   silently fails if that session doesn't exist yet (probably not OIDC-specific).

Not OIDC-specific, but found on the Connector path:

5. **Memory:** the Kiro server and agent don't fit next to the editor in a 1 GiB devfile container (the
   python sample); the container is OOMKilled and the session drops. Users need a larger `memoryLimit` (or a
   UDI-based devfile), and the Connector could warn about it.
6. **`$HOME`:** images that set their own `HOME` (UBI language images: `/opt/app-root/src`) keep `~`, the
   Kiro server and Kiro's state off the persistent volume; they are lost on every restart.

Rollback: run 1 at 02:42–02:43 (DevWorkspace deleted with `oc`; PV released and deleted). Run 2 at 00:05
(deleted from the Connector; no DevWorkspace, PVC, pod, route or service left, no PV bound; only the per-user
ConfigMaps and Secrets from namespace creation remain; webhook 2/2). Kiro state, settings and the local OIDC
token cache restored on the desktop after each run.
