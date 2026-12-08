# Phase 3 test plan: Kiro IDE to Dev Spaces

Written 2026-12-07 from the static research in `docs/research/`. There are two connection paths. **The
Connector path is the focus.** The SSH path is secondary and tested afterwards for comparison.

| | Connector path (primary) | SSH path (secondary) |
|---|---|---|
| Kiro extension | `redhat.devspaces-remote-connector` (TP 3.29) | `redhat.devspaces-remote-ssh` plus `jeanp413.open-remote-ssh` |
| Transport | Kubernetes exec and port-forward through the API server | `oc port-forward` to sshd :2022, landing page on :3400 via che-gateway |
| Workspace editor | Any (default che-code) | "Kiro (desktop) (SSH)" editor |
| Desktop needs | Network access to the **OpenShift API server** (:6443) and OAuth; `~/.kiro/argv.json` proposed-API entry | `oc` on PATH; access to the API server for `oc login` and port-forward; the `kiro://` handler |
| Known blockers | Credential copy into the pod (security decision) | `url=undefined` unless #27 lands; the 403 for ordinary users (#6) |
| Remote server | Kiro REH from `prod.download.desktop.kiro.dev` (pod egress) | Same (Open Remote SSH uses Kiro's product.json template) |

Effort: S is under 1 hour, M is a half day, L is a day or more. "opencode" means a delegated worker
that Claude verifies.

## Connector path

### Before a cluster

| ID | Task | Effort | Who | Cluster? | Done when |
|---|---|---|---|---|---|
| C1 | Prepare Kiro: install `redhat.devspaces-remote-connector` from OpenVSX in Kiro 1.6.42, add `"enable-proposed-api": ["redhat.devspaces-remote-connector"]` to `~/.kiro/argv.json`, restart Kiro | S | Dan (Claude edits argv.json) | No | The Dev Spaces icon shows in the Activity Bar, and the extension log shows `Remote authority resolver registered` |
| C2 | Settings profile for the test: `devspaces.logLevel: debug`, plus a documented toggle for `devspaces.kiroCopyCredentials` and `devspaces.syncKiroIDECredentials` (both default true) | S | Claude | No | Settings snippet in this doc (below) |
| C3 | Cluster setup script (backlog #11, adjusted): Dev Spaces 3.31.x operator; CheCluster with `disableContainerBuildCapabilities: true`; an htpasswd **non-admin** test user; an audit profile that records exec request URIs (for C14); optional EgressFirewall manifest using C5's allowlist — **Done 2026-12-07** (offline: shellcheck, yamllint, kubeconform pass; stub-`oc` dry runs. Claude fixed the IdP patch for clusters with no existing IdPs. Not yet run on a cluster) | M | opencode | No to write, yes to run | yamllint passes; kubeconform passes; dry run reviewed |
| C4 | Evidence collector script `scripts/collect-evidence.sh <ns> <workspace>`. Captures pod spec, SCC annotation, container limits, `ps` in the dev container, `~/.kiro-server` contents, whether `~/.aws/sso/cache/kiro-auth-token.json` exists (presence and mode only, **never contents**), events, and DevWorkspace status. Writes to `docs/evidence/<date>/` — **Done 2026-12-07** (offline: shellcheck clean, 9/9 bats tests with stub `oc`; run with `bats test/`) | M | opencode | No to write | `shellcheck` is clean, and the offline test with stub `oc` passes |
| C5 | Egress allowlist discovery: run the 3.31.5 UDI in podman **as UID 10001** (which passes Kiro's home check), connect with Kiro's built-in "Connect to Host" over local sshd, route the container through a logging proxy, and record the hosts the Kiro REH and agent contact | M | opencode builds the container and proxy; Dan does the Kiro clicks; Claude reads the logs | No | Hostname list with purpose, in `docs/research/kiro-egress.md` |
| C6 | Decide the credential stance for the test (backlog #28): test both default ON and OFF, and record the security implications | S | Claude | No | Decision noted in this doc |
| C7 | Optional: a local OpenShift (OpenShift Local/CRC) with Dev Spaces, to rehearse C9–C12 before a real cluster | L | Claude | Local only | The Connector connects to a CRC workspace |

### On a cluster

| ID | Task | Effort | Who | Cluster? | Done when |
|---|---|---|---|---|---|
| C8 | Get OpenShift 4.2x with Dev Spaces 3.31.x; run C3; `preflight.sh` | M | Dan orders it; Claude runs the scripts | Yes | Dashboard reachable; the test user can log in |
| C9 | **Network and RBAC gate:** from the desktop, `curl -sk https://api.<cluster>:6443/version` succeeds. As the test user, `oc auth can-i create pods/exec` and `oc auth can-i create pods/portforward` in the user namespace both return `yes` | S | Claude | Yes | Both checks pass and are recorded. If the API server is unreachable from the desktop, stop and go to the SSH path |
| C10 | Sign in with the Connector: Dev Spaces icon, then Sign In, enter the dashboard URL, browser OAuth as the test user | S | Dan | Yes | The cluster and namespace show in the sidebar; namespace provisioning completes |
| C11 | Create and start a workspace from the Connector ("New Workspace" from a Git URL, default editor), then **Connect** | S | Dan; Claude watches pod events | Yes | A Kiro remote window opens with no SSH or Kiro editor involved |
| C12 | **Remote proof:** in the Kiro terminal, `hostname` is the pod name and `id` shows the workspace UID; REH present in `~/.kiro-server`; edit a file and check with `oc exec`; run a build or test in the pod | S | Dan; Claude runs C4 | Yes | Evidence in `docs/evidence/` |
| C13 | **Kiro agent remote, credential copy ON (default):** create a spec and let the agent edit and run tests. Record that the token file exists in the pod and where it lives (PVC or ephemeral) | M | Dan; Claude checks the pod | Yes | The agent works; token location and mode recorded |
| C14 | **Audit check:** does the exec command carrying the base64 token appear in API server audit logs, at the cluster's default profile and at the C3 profile? | S | Claude (cluster-admin) | Yes | Yes or no per profile, with a redacted log excerpt |
| C15 | **Credential copy OFF:** set both settings false, delete the token in the pod, reconnect. Does the remote agent prompt for its own Builder ID sign-in, and does it work? | S | Dan | Yes | Result recorded; recommendation for #28 |
| C16 | **Governance proofs:** a CPU or memory stress run is capped at the devfile limits; `openshift.io/scc: restricted-v2` and no escalation; workspace idles per `secondsOfInactivityBeforeIdling` while Kiro is connected (or not); the user can't reach another user's namespace | M | Claude runs it; Dan keeps Kiro connected | Yes | Each check passes or fails with evidence |
| C17 | **Restricted egress:** apply an EgressFirewall with the C5 allowlist; the connect, REH install and agent still work; something outside the list is blocked | M | Claude | Yes | Minimal allowlist confirmed |
| C18 | **Resilience:** delete the pod mid-session. The Connector auto-reconnects (`devspaces.reconnect.*`) and the REH is reinstalled on the new pod. Also stop and restart the workspace from the sidebar | S | Dan and Claude | Yes | Behavior recorded |
| C19 | Optional, air-gapped variant: `devspaces.rehDownloadUrl` pointing at an internal mirror, or `usePreinstalledServer` with a UDI-derived image containing the Kiro REH | L | Claude, opencode builds the image | Yes | The connection works with no egress to `kiro.dev` |
| C20 | Write-up: results, recommendation, customer prerequisites (API reachability, RBAC, egress list, credential setting), screenshots | M | opencode drafts, Claude reviews | After | `docs/findings.md` and the README updated |

### C2 settings snippet (Kiro user settings.json)

```jsonc
{
  "devspaces.logLevel": "debug",
  // C13 runs with defaults (true). For C15 set both to false:
  "devspaces.kiroCopyCredentials": true,
  "devspaces.syncKiroIDECredentials": true
}
```

## SSH path (secondary, after the Connector)

| ID | Task | Effort | Who | Cluster? | Done when |
|---|---|---|---|---|---|
| S1 | Backlog #27: `provision.sh` injects `CHE_DASHBOARD_URL` and `CLUSTER_CONSOLE_URL` into `che-code-sshd-kiro-page` | S | opencode | No | Offline test shows both env vars in the rendered template |
| S2 | Install `oc` locally; install `redhat.devspaces-remote-ssh` and `jeanp413.open-remote-ssh` in Kiro (a separate Kiro profile keeps it apart from the Connector) | S | Dan | No | Both extensions active |
| S3 | Backlog #6 and #20: research, then fix, the 403 without a login page for workspaces created by ordinary users | M | Claude with opencode | Research no, fix yes | `connect.sh` shows the login page for the user's workspace |
| S4 | Provision with the Kiro SSH editor as the non-admin user; open the landing page; the `kiro://` handoff runs `oc login`, port-forward and Open Remote SSH | M | Dan; Claude watches | Yes | `hostname` in the Kiro terminal is the pod; `/tmp/sshd.log` shows the session |
| S5 | Repeat C12, C13 and C16 on this path, and compare with the Connector: setup steps, prerequisites, reconnect, security | M | Dan and Claude | Yes | Comparison table in `docs/findings.md` |

## Suggested order

1. Now, in parallel: C1 and C2 (Dan with Claude), C3 and C4 (opencode), C6 (Claude). Then C5.
2. On a cluster: C8 then C9 (the go/no-go gate), C10 to C15, then C16 to C18.
3. Afterwards: S1 to S5, then C20.
