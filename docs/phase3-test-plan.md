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
| C1 | Prepare Kiro: install `redhat.devspaces-remote-connector` from OpenVSX in Kiro 1.6.42, add `"enable-proposed-api": ["redhat.devspaces-remote-connector"]` to `~/.kiro/argv.json`, restart Kiro — **Done 2026-12-07:** Connector 0.11.1 (3627da0) in Kiro 1.6.42; log shows `Remote authority resolver registered (K8s exec transport)`. Gotcha: a missing comma in `argv.json` makes Kiro silently ignore the file; the log then says `CANNOT use API proposal: resolvers ... will delegate to Remote-SSH` | S | Dan (Claude edits argv.json) | No | The Dev Spaces icon shows in the Activity Bar, and the extension log shows `Remote authority resolver registered` |
| C2 | Settings profile for the test: `devspaces.logLevel: debug`, plus a documented toggle for `devspaces.kiroCopyCredentials` and `devspaces.syncKiroIDECredentials` (both default true) — **Done 2026-12-07:** `devspaces.logLevel: debug` set; credential settings left at their defaults (true) for C13 | S | Claude | No | Settings snippet in this doc (below) |
| C3 | Cluster setup script (backlog #11, adjusted): Dev Spaces 3.31.x operator; CheCluster with `disableContainerBuildCapabilities: true`; an htpasswd **non-admin** test user; an audit profile that records exec request URIs (for C14); optional EgressFirewall manifest using C5's allowlist — **Done 2026-12-07** (offline: shellcheck, yamllint, kubeconform pass; stub-`oc` dry runs. Claude fixed the IdP patch for clusters with no existing IdPs. Not yet run on a cluster) | M | opencode | No to write, yes to run | yamllint passes; kubeconform passes; dry run reviewed |
| C4 | Evidence collector script `scripts/collect-evidence.sh <ns> <workspace>`. Captures pod spec, SCC annotation, container limits, `ps` in the dev container, `~/.kiro-server` contents, whether `~/.aws/sso/cache/kiro-auth-token.json` exists (presence and mode only, **never contents**), events, and DevWorkspace status. Writes to `docs/evidence/<date>/` — **Done 2026-12-07** (offline: shellcheck clean, 9/9 bats tests with stub `oc`; run with `bats test/`) | M | opencode | No to write | `shellcheck` is clean, and the offline test with stub `oc` passes |
| C5 | Egress allowlist discovery: run the 3.31.5 UDI in podman **as UID 10001** (which passes Kiro's home check), connect with Kiro's built-in "Connect to Host" over local sshd, route the container through a logging proxy, and record the hosts the Kiro REH and agent contact — **Done 2026-12-08:** 6 hosts recorded (`docs/research/kiro-egress.md`), template filled (`cluster/egressfirewall-template.yaml`). Model traffic leaves from the pod; a remote sign-in also stores a token in the pod | M | opencode builds the container and proxy; Dan does the Kiro clicks; Claude reads the logs | No | Hostname list with purpose, in `docs/research/kiro-egress.md` |
| C6 | Decide the credential stance for the test (backlog #28): test both default ON and OFF, and record the security implications — **Done 2026-12-07:** see "C6 decision" below | S | Claude | No | Decision noted in this doc |
| C7 | Optional: a local OpenShift (OpenShift Local/CRC) with Dev Spaces, to rehearse C9–C12 before a real cluster | L | Claude | Local only | The Connector connects to a CRC workspace |

### On a cluster

| ID | Task | Effort | Who | Cluster? | Done when |
|---|---|---|---|---|---|
| C8 | Get OpenShift 4.2x with Dev Spaces 3.31.x; run C3; `preflight.sh` | M | Dan orders it; Claude runs the scripts | Yes | Dashboard reachable; the test user can log in |
| C9 | **Network and RBAC gate:** from the desktop, `curl -sk https://api.<cluster>:6443/version` succeeds. As the test user, `oc auth can-i create pods/exec` and `oc auth can-i create pods/portforward` in the user namespace both return `yes` | S | Claude | Yes | Both checks pass and are recorded. If the API server is unreachable from the desktop, stop and go to the SSH path |
| C10 | Sign in with the Connector: Dev Spaces icon, then Sign In, enter the dashboard URL, browser OAuth as the test user | S | Dan | Yes | The cluster and namespace show in the sidebar; namespace provisioning completes |
| C11 | Create and start a workspace from the Connector ("New Workspace" from a Git URL, default editor), then **Connect** | S | Dan; Claude watches pod events | Yes | A Kiro remote window opens with no SSH or Kiro editor involved |
| C12 | **Remote proof:** in the Kiro terminal, `uname -n` is the pod name (the UDI has no `hostname` binary) and `id` shows the workspace UID; REH present in `~/.kiro-server`; edit a file and check with `oc exec`; run a build or test in the pod | S | Dan; Claude runs C4 | Yes | Evidence in `docs/evidence/` |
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

### C6 decision: how we test credential copying (2026-12-07)

**What happens by default.** In Kiro, the Connector copies the desktop's
`~/.aws/sso/cache/kiro-auth-token.json` (and the client-registration file) into the pod's
`$HOME/.aws/sso/cache/`. It passes the file base64-encoded inside a `kubectl exec` command string
(`devspaces-remote-connector` `src/commands/workspaceHelpers.ts#L56`). Both
`devspaces.kiroCopyCredentials` and `devspaces.syncKiroIDECredentials` gate it, and both default to
true in Kiro.

**Risks to measure:**

| Risk | Why it matters | Measured in |
|---|---|---|
| The token lands in `$HOME` on the workspace PVC and survives the session | Anyone with exec rights in the user namespace, including cluster admins and backup tooling, can read a long-lived Kiro refresh token | C13 (location, mode, PVC or ephemeral) |
| The token travels in the exec request URI | OpenShift's **Default** audit profile logs request URIs at Metadata level, so the base64 token may be written to API server audit logs and forwarded to the SIEM | C14 |
| Shared or impersonated namespaces | A token copied into a namespace another identity can exec into lets that identity call Kiro as the user | C13/C14 (note only) |
| Turning it off breaks the remote agent | Without a token the remote Kiro agent needs its own sign-in. Kiro's built-in remote forwards only Google/GitHub sign-ins, so Builder ID users sign in again | C15 |

**Test matrix:**

| Run | `kiroCopyCredentials` | `syncKiroIDECredentials` | Expect | Record |
|---|---|---|---|---|
| C13 | true (default) | true (default) | The agent works immediately | Token file present: path, mode, owner, size, mtime (`collect-evidence.sh`, never the contents); whether `$HOME` is on a PVC |
| C14 | true | true | n/a | `grep` the kube-apiserver audit log for the exec of `kiro-auth-token`; record yes or no and a **redacted** excerpt. Treat the copied token as compromised afterwards: sign out of Kiro on the desktop, which revokes it, before ending the test |
| C15 | **false** | **false** | The remote window prompts for its own Kiro sign-in | First delete `$HOME/.aws/sso/cache/kiro-auth-token.json` in the pod; check the sign-in flow works from the pod's network position; check the agent works |


**Hygiene during testing:** use a throwaway Builder ID or test account if possible, never paste token
contents into notes or logs, and delete the workspace (and PVC) at the end.

**Provisional customer recommendation** (confirm after C13–C15): set both settings to `false` and have
users sign in to Kiro inside the remote window. Recommend copying only if C14 shows the token isn't
audit-logged and the customer accepts tokens at rest on workspace PVCs. Raise the URI-borne token with
the Connector maintainers. Writing the file over the exec stdin stream, instead of the command
string, would keep it out of the request URI.

## SSH path (secondary, after the Connector)

| ID | Task | Effort | Who | Cluster? | Done when |
|---|---|---|---|---|---|
| S1 | Backlog #27: `provision.sh` injects `CHE_DASHBOARD_URL` and `CLUSTER_CONSOLE_URL` into `che-code-sshd-kiro-page` — **Done 2026-12-08:** `editor_devfile_to_template` in lib.sh; 10 bats tests | S | opencode | No | Offline test shows both env vars in the rendered template |
| S2 | Install `oc` locally; install `redhat.devspaces-remote-ssh` and `jeanp413.open-remote-ssh` in Kiro (a separate Kiro profile keeps it apart from the Connector) — `oc` 4.22.18 present. The Kiro CLI can't create profiles: Dan creates profile `Dev Spaces SSH` in the UI, then `kiro --profile "Dev Spaces SSH" --install-extension <id>`. **Installed 2026-12-08:** `jeanp413.open-remote-ssh@0.6.2`, `redhat.devspaces-remote-ssh@0.7.2` in that profile (signatures valid); the Default profile keeps only the Connector | S | Dan | No | Both extensions active |
| S3 | Backlog #6 and #20: research, then fix, the 403 without a login page for workspaces created by ordinary users | M | Claude with opencode | Research no, fix yes | `connect.sh` shows the login page for the user's workspace |
| S4 | Provision with the Kiro SSH editor as the non-admin user; open the landing page; the `kiro://` handoff runs `oc login`, port-forward and Open Remote SSH | M | Dan; Claude watches | Yes | `uname -n` in the Kiro terminal is the pod; `/tmp/sshd.log` shows the session |
| S5 | Repeat C12, C13 and C16 on this path, and compare with the Connector: setup steps, prerequisites, reconnect, security | M | Dan and Claude | Yes | Comparison table in `docs/findings.md` |

## Suggested order

1. Now, in parallel: C1 and C2 (Dan with Claude), C3 and C4 (opencode), C6 (Claude). Then C5.
2. On a cluster: C8 then C9 (the go/no-go gate), C10 to C15, then C16 to C18.
3. Afterwards: S1 to S5, then C20.

## Cluster status (2026-12-08)

The shared lab cluster `rhoai-gqdxv` uses **external OIDC (Keycloak)** with no OpenShift OAuth server.
The Connector signs in through the OAuth server's `openshift-cli-client`, so it probably can't sign in
there. See `docs/research/cluster-survey-rhoai-gqdxv.md` for the survey and options: an OIDC-cluster
test, a separate cluster with the built-in OAuth server, or both. Dan decides before Batch B.

### Results on rhoai-gqdxv (external OIDC), 2026-12-08

- C8: Dev Spaces 3.31.5 installed per the external-IdP procedure (Batch B). The dashboard sign-in as a
  non-admin Keycloak user works.
- C9: RBAC gate **passes** (`pods/exec` and `pods/portforward` allowed in `devspaces-user1-devspaces`);
  API reachability from the desktop passes.
- C10: **fails on this cluster type.** Connector 0.11.1 has no OIDC sign-in, so C11–C18 can't run here.
  See `docs/batch-b-rhoai-gqdxv.md` ("B6") for the log trace.
  - TLS prerequisite found along the way: default self-signed cluster certificates need
    `NODE_EXTRA_CA_CERTS`, or validation turned off.
- Next options: a cluster with the built-in OAuth server for C10–C18 (option B in
  `docs/research/cluster-survey-rhoai-gqdxv.md`; Dan ruled this out on 2026-12-08), and/or the SSH path
  (S4) on this cluster, which tests `oc login` with the OIDC exec plugin.

### SSH path results on rhoai-gqdxv (Batch C), 2026-12-08/09

| Check | Result | Evidence (`docs/evidence/batch-c-ssh-rhoai-gqdxv/`) |
|---|---|---|
| S4: OIDC `oc` login (exec plugin), port-forward, SSH into the pod | Pass | `retry-2026-12-09/desktop-processes.txt` |
| S4: Kiro server starts | Fail as shipped (CRW-14596, `GLIBCXX_3.4.30 not found`); **pass with `unset LD_LIBRARY_PATH`** in `~/.sshd_profile` | `kiro-server-diagnosis.txt`, `retry-2026-12-09/pod-kiro-server.txt` |
| C12 on SSH: terminal in the pod, file edit on the PVC | Pass | `retry-2026-12-09/kiro-terminal-proof.txt`, `file-edit-proof.txt` |
| C13 on SSH: agent creates and runs code in the pod | Pass, no extra sign-in | `retry-2026-12-09/agent-proof.txt` |
| C16 (partial): idling while connected | The workspace idled after 30 min while Kiro was connected | (observed; pod restarted) |
| Reconnect via the link with no Kiro running | Fails: the browser starts Kiro with the desktop session's `KUBECONFIG` | (observed) |

Not run: C14 audit-log check, C15 credential copy off, C16 limits and SCC proofs beyond `restricted-v2`
in `pod.yaml`, C17 egress, C18 resilience.
