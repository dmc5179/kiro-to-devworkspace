# What is official, and what is not

Researched 2026-10-16 against the Red Hat Customer Portal (documentation,
solutions, errata) and the AWS blog post saved in the repository root.
Updated 2026-12-07/08 from the research notes in [docs/research/](research/)
(Connector extension, Kiro 1.x extensions, `url=undefined`, UDI requirements,
egress, external-OIDC survey) and [docs/phase3-test-plan.md](phase3-test-plan.md).
Updated 2026-12-28 with the live-cluster results of the SSH path (Batch C) and the
Connector on external OIDC (Batch D). New claims carry the VERIFIED / INFERRED / UNVERIFIED tag used in those notes.

## Officially documented by Red Hat

**The Kiro integration is a real, shipped Dev Spaces feature.** It is an
*editor definition*, selectable from the dashboard's Editor Selector — not
something you assemble yourself out of devfile components.

[Dev Spaces 3.26 release notes, §4.1 "Kiro SSH local-to-remote support"][rn326]
(Jira CRW-9401):

> Red Hat OpenShift Dev Spaces now includes native support for the Kiro editor
> as a local-to-remote SSH IDE. This update introduces a dedicated editor
> definition tile in the dashboard, allowing you to connect a local Kiro
> desktop application directly to running workspaces.

### Support status

**Technology Preview.** The release notes are explicit: not supported under
Red Hat production SLAs, may not be functionally complete, not recommended for
production use. See [Technology Preview Features Support Scope][tpscope].

| Feature | Status | Since | Reference |
|---|---|---|---|
| Kiro (desktop) (SSH) editor | Technology Preview; still TP in 3.31.5 (checked 2026-12-07) (updated 2026-12-08) | 3.26 | release notes §4.1, CRW-9401 |
| Visual Studio Code (desktop) (SSH) editor | GA in 3.27 | TP in 3.24 | [Solution 7133751][sol7133751] |
| Dev Spaces Connector extension (`redhat.devspaces-remote-connector`) | Technology Preview | 3.29 | CRW-10968 |
| URI handler for local-to-remote SSH (`vscode://redhat.devspaces-remote-ssh`) | Technology Preview | 3.29 | CRW-11426 |
| IBM Bob SSH local-to-remote editor | Technology Preview | 3.31 | CRW-11624 |
| Dev Spaces on clusters with external OIDC authentication | Supported | 3.29 | known issue CRW-9763 through 3.28 |

The **Dev Spaces Connector extension** (TP 3.29, CRW-10968) is documented as
"Connecting to workspaces from a local IDE with the Dev Spaces Connector
extension": it connects a local Kiro or VS Code to workspaces with OAuth2,
sidebar workspace management and auto-reconnect, "without requiring SSH or CLI
tools". It is published on OpenVSX as `redhat.devspaces-remote-connector`.
Static analysis of the published VSIX and its source confirms the mechanism —
Kubernetes exec and port-forward, no SSH — and one sign-in path: browser OAuth
against the OpenShift OAuth server. VERIFIED against the code, and on a cluster in Batch D (2026-12; below). See
[research/devspaces-connector.md](research/devspaces-connector.md).

External-OIDC support is documented for **Dev Spaces itself** from 3.29 (it
was known issue CRW-9763 through 3.28). Connecting a *local IDE* to an
external-OIDC cluster is not documented anywhere. The Connector's sign-in
fails there (VERIFIED 2026-12-08; CRW-15054, CRW-15075), while the SSH path
works (VERIFIED 2026-12-09) — see
[research/cluster-survey-rhoai-gqdxv.md](research/cluster-survey-rhoai-gqdxv.md)
and "Connector on external OIDC: Batch D results" below.

### Documented known issues

| Issue | Releases | Workaround |
|---|---|---|
| Kiro desktop 0.8.206 fails after Google sign-in: "Too many authentication failures" | 3.26 | **Sign in with an AWS Builder ID instead.** Logs at `/tmp/sshd.log` in the dev container |
| Kiro remote extension host does not install in air-gapped clusters | 3.27.1–3.28.2 | None published |
| SSH connection to workspaces fails when nested containers are enabled (CRW-10545) | 3.28.1, 3.28.2 | None published; disable container build capabilities to test |
| SSH from local IDEs fails on UBI 9 based workspaces until you move to the latest UBI 9 image (CRW-11081) | 3.30 | Move to the latest UBI 9 image; this repository re-pinned its devfile to the 3.31.5 UDI digest on 2026-12-07 (updated 2026-12-08) |
| On external-OIDC clusters the workspace kubeconfig token is not refreshed (CRW-14511), so `oc` inside a workspace stops working after about 5 minutes | 3.29+ (external-OIDC clusters) | None noted |

`scripts/preflight.sh` checks for the air-gapped-REH and nested-container
conditions.

### Version floor

The release notes place the editor tile in **3.26**. The AWS blog says 3.25 or
later. Where they disagree, trust the release notes — `MIN_DEVSPACES_VERSION`
in `scripts/lib.sh` is set to 3.26. **3.29** is the floor for the Connector
extension and for external-OIDC clusters (updated 2026-12-08).

## Documented by AWS or Kiro, not by Red Hat

The step-by-step connection procedure appears only in the AWS blog,
[*Cloud development Meets Agentic AI: Kiro and Red Hat OpenShift Dev Spaces*][blog]
(27 Apr 2026). It is co-authored by Balaji Sivasubramanian, Senior Director of
Product at Red Hat for the Dev Spaces portfolio, so it is a joint announcement
rather than third-party speculation — but it is not product documentation and
carries no support commitment.

From the blog:

- Kiro extensions required: **DevSpaces Local/Remote Support** and **Open Remote SSH**
- Connection URL format: `https://${CLUSTER_URL}/${USER}/${DEVWORKSPACE_NAME}/3400/`
- Port forwarding is built into Kiro's SSH support; no extra networking setup
- Kiro is licensed separately from OpenShift

### What kiro.dev documents (updated 2026-12-08)

Kiro's own docs (checked 2026-12-07) describe the other half of the picture.
None of this is Red Hat documentation:

- **Kiro 1.x has its own built-in Remote SSH** ("Kiro: Connect to Host…",
  `kiroRemote.*` settings). The Dev Spaces SSH editor path instead uses two
  third-party extensions: *DevSpaces Local/Remote Support - SSH*
  (`redhat.devspaces-remote-ssh`) and *Open Remote SSH*
  (`jeanp413.open-remote-ssh`). The `kiro://` handoff opens an
  `ssh-remote+<workspace>` authority, which only Open Remote SSH resolves —
  Kiro allowlists it in `product.json` — while the built-in remote registers
  only `kiro-ssh`/`kiro-cloud`/`kiro-managed` and never picks the handoff up.
  Open Remote SSH downloads **Kiro's own remote extension host** using Kiro's
  `product.json` template. `oc` must be on the local PATH for the
  `oc login`/port-forward steps. VERIFIED by reading the extension and
  `product.json` sources:
  [research/kiro1x-devspaces-extensions.md](research/kiro1x-devspaces-extensions.md)
- **Remote-host requirements** (the workspace pod is the remote host): Linux
  x64/ARM64 with glibc 2.28 or later; at least 4 GiB free on the filesystem
  holding `$HOME`; a home directory that other users cannot write to;
  `/bin/sh` and `stat which flock tar gzip sha256sum diff find id sort
  readlink`; HTTPS egress to Kiro download, auth and service endpoints, with
  `kiroRemote.httpProxy`/`kiroRemote.httpsProxy` for proxies. Kiro documents
  **no air-gapped option**, which matches the Dev Spaces air-gap known issue
  above. Measured against UDI 3.31.5 in the UDI section below.
- **Agent work runs on the remote host.** "Your files, terminal commands, and
  Kiro agent work run on that host" — so Kiro service calls can leave from the
  cluster, not only the desktop (measured; see the egress section below). The
  remote window has **its own Kiro sign-in**; the built-in remote forwards
  only Google/GitHub sign-ins, so an AWS Builder ID signs in again in the
  remote window.

Red Hat's own IDE documentation (*Choose and configure your IDE*) covers only
VS Code and JetBrains. There is **no Red Hat procedure page for Kiro** in
3.26–3.31 (updated 2026-12-07) — which is why the first pass of this research
came back negative. The feature is documented in release notes and known
issues only.

## Connection methods compared (updated 2026-12-28)

Two ways to attach a local Kiro to a Dev Spaces workspace. Facts from
[docs/phase3-test-plan.md](phase3-test-plan.md),
[research/devspaces-connector.md](research/devspaces-connector.md),
[research/kiro1x-devspaces-extensions.md](research/kiro1x-devspaces-extensions.md)
and [research/cluster-survey-rhoai-gqdxv.md](research/cluster-survey-rhoai-gqdxv.md).

| | Connector path (primary focus) | SSH path (secondary) |
|---|---|---|
| Kiro extensions | `redhat.devspaces-remote-connector` (TP 3.29, CRW-10968) | `redhat.devspaces-remote-ssh` plus `jeanp413.open-remote-ssh` |
| Transport | Kubernetes exec and port-forward through the API server; no SSH, no sshd in the pod | SSH to sshd on `:2022` in the dev container via `oc port-forward`; `:3400` landing page behind che-gateway and OAuth |
| Workspace editor | Any, including the default; the Kiro editor tile is not used | "Kiro (desktop) (SSH)" editor definition |
| Desktop prerequisites | Network access to the OpenShift API server (`:6443`) and a browser for OAuth; a proposed-API entry for the extension in `~/.kiro/argv.json` | `oc` on the PATH; API server access for `oc login` and port-forward; the `kiro://` handler; a real `url` in the landing-page link |
| Auth | Browser OAuth against the OpenShift OAuth server (client `openshift-cli-client`) | Interactive browser OAuth on the `:3400` gateway; the extension then runs `oc login` |
| Works on external-OIDC clusters? | **No (VERIFIED 2026-12-08, Connector 0.11.1).** `/.well-known/oauth-authorization-server` returns 404; the fallback keeps only the Keycloak host from the dashboard redirect and opens `<keycloak>/oauth/authorize?client_id=openshift-cli-client`, which returns 404, so sign-in times out. Dev Spaces itself works on the same cluster. Also needs trusted certs or `NODE_EXTRA_CA_CERTS` ([batch-b-rhoai-gqdxv.md](batch-b-rhoai-gqdxv.md)). **With a valid token, everything after sign-in works, but token refresh is also missing** (VERIFIED 2026-12-23, Batch D; see below) | **Yes (VERIFIED 2026-12-09, Batch C)**, when the desktop `oc` is already signed in with `oc login --exec-plugin=oc-oidc` and Kiro inherits that `KUBECONFIG`; needs the CRW-14596 workaround on 3.31 ([howto-kiro-ssh-external-oidc.md](howto-kiro-ssh-external-oidc.md)) |
| Credential handling | Copies the desktop's Kiro sign-in token into the pod by default (`devspaces.kiroCopyCredentials` and `devspaces.syncKiroIDECredentials`, both default true in Kiro) | No copy by the extension; the remote window signs in itself, which also writes a token into pod `$HOME` |
| Status (2026-12-28) | Sign-in blocked on external OIDC (CRW-15054, CRW-15075); with a token, connect, Kiro server, terminal, agent, stop and delete all passed (Batch D). Not tested on a built-in-OAuth cluster | End to end on external OIDC: terminal, PVC edits and the Kiro agent in the pod (Batch C, [evidence](evidence/batch-c-ssh-rhoai-gqdxv/)) |

The deployment gate on the Connector path is desktop-to-API-server network
reachability: many corporate networks expose only `*.apps`, not `:6443`. VERIFIED
as a code requirement; reachability is site-specific.

### Connector on external OIDC: Batch D results (2026-12-11 and 2026-12-23)

The stock Connector 0.11.1 in Kiro 1.6.42 was given a valid `oc-cli` OIDC access
token (5-minute lifetime) as if sign-in had worked, on OpenShift 4.22.18 with
external OIDC (Keycloak) and Dev Spaces 3.31.5. Full table and logs:
[evidence/batch-d-connector-oidc/results.md](evidence/batch-d-connector-oidc/results.md).
All VERIFIED on the cluster unless marked.

- **Sign-in is the main blocker, not the only one.** With a token, cluster and
  namespace discovery, the workspace list, connect over the exec transport
  (about 14 s), the Kiro server, the remote terminal, file edits on the PVC, the
  Kiro agent creating and running code, and stop and delete from the sidebar all
  worked unchanged.
- **Token refresh is required.** After expiry, open connections (terminal, agent)
  keep working, but every new API call gets 401 within seconds, and any reconnect
  (window reload, restart) starts the browser sign-in that can't succeed on OIDC.
  With a new token, Kiro reconnects to the existing workspace.
- **The refresh window doesn't fit short tokens.** The Connector treats a token
  as due for refresh 5 minutes before expiry, so a 5-minute token is due at
  issue; each sidebar action then blocks 120 s on a browser refresh attempt
  before falling back to the stored token.
- **"Create workspace" is done by the dashboard in the browser**
  (`#/load-factory?url=…`), not by the Connector. If the browser isn't signed in
  to the dashboard yet, the first attempt silently does nothing (the fragment is
  lost in the sign-in redirect). INFERRED to be the same on built-in-OAuth
  clusters.
- **Memory.** The devfile python sample's container (1280 MiB limit including the
  editor's share) was OOMKilled twice once the Kiro server and agent were active,
  dropping the session. With a 4 GiB limit it ran at about 1.1 GiB. Applies to
  any connection method that runs the Kiro server in the dev container.
- **`$HOME` off the volume.** UBI language images set `HOME=/opt/app-root/src`,
  but Dev Spaces mounts the persistent home at `/home/user`, so `~`,
  `~/.kiro-server` and Kiro's state are lost on every container restart. The UDI
  uses `/home/user` and is not affected. Work in `/projects`.
- **`LD_LIBRARY_PATH` (CRW-14596) did not affect the Connector path**: its Kiro
  server starts without the SSH path's workaround.

Fix options are listed in CRW-15054 (kubeconfig with an exec plugin; built-in
OIDC discovery; a clear "not supported" error, CRW-15075). This repository does
not prototype a fix; the design is left to engineering.

## Kiro remote: data flow and egress (updated 2026-12-08)

Measured 2026-12-08 in the local [egress lab](../egress-lab/README.md); full
detail in [research/kiro-egress.md](research/kiro-egress.md). Setup: the 3.31.5
UDI as UID 10001 on an internal podman network behind a logging squid proxy,
Kiro 1.6.42 built-in Remote SSH, AWS Builder ID sign-in in the remote window.

Hosts contacted **from the workspace**:

| Host | Port | When | Purpose (INFERRED from name and timing) |
|---|---|---|---|
| `prod.download.desktop.kiro.dev` | 443 | On first connect | Kiro REH download |
| `oidc.us-east-1.amazonaws.com` | 443 | Sign-in | AWS SSO OIDC: Builder ID client registration and token |
| `app.kiro.dev` | 443 | Sign-in | Kiro sign-in web app |
| `management.us-east-1.kiro.dev` | 443 | Through the session | Kiro profile and management API |
| `runtime.us-east-1.kiro.dev` | 443 | Agent use | Kiro agent runtime (model calls) |
| `telemetry.us-east-1.kiro.dev` | 443 | Through the session | Telemetry |

Findings:

1. **Model traffic leaves from the workspace, not the desktop.**
   `runtime.us-east-1.kiro.dev` was reached through the pod's proxy while the
   agent worked. Network and security reviews must treat the **cluster** as the
   source of AI-service traffic, with code context in it. VERIFIED (measured).
3. **Region-specific endpoints.** Every service host observed is `us-east-1`,
   matching a Builder ID sign-in. Other sign-in methods or Kiro regions would
   likely use different hosts. UNVERIFIED — re-measure for the customer's
   sign-in method.
4. **REH footprint.** The remote extension host used about **1.3 GiB RSS across
   9 Node processes**. Size workspace memory limits accordingly (the devfile's
   6 GiB limit is fine; 2 GiB would be tight). Measured locally. On the cluster
   (Batch D, Connector path) the dev container used about 1.1 GiB with the
   Kiro server, agent and the default editor running, and a 1280 MiB limit was
   OOMKilled (VERIFIED 2026-12-23).
5. **Install folders.** The built-in remote installs into `~/.kiro-ssh/`; the
   Connector uses `~/.kiro-server/` (VERIFIED 2026-12-11, C12). On images whose
   `$HOME` is not on the PVC, that folder is reinstalled after every restart.

**Credential stance (test-plan item C6, provisional — confirm after C13–C15 on
a cluster):** set both `devspaces.kiroCopyCredentials` and
`devspaces.syncKiroIDECredentials` to `false` and have users sign in to Kiro
inside the remote window. Recommend copying only if the audit check (C14) shows
the token is not written to API-server audit logs and the customer accepts
tokens at rest on workspace PVCs. In **both** modes, protect workspace PVCs
(exec RBAC, backup handling). Source:
[docs/phase3-test-plan.md, "C6 decision"](phase3-test-plan.md). Exception:
customers on an external IdP through IAM Identity Center cannot sign in inside
the remote window by device flow, so credential copying may be their only way
to give the remote agent a token — UNVERIFIED, retest in C15 (see below).

### Data flow, sign-in methods and telemetry (updated 2026-12-08)

Source: [research/kiro-data-flow.md](research/kiro-data-flow.md) (backlog #14;
from kiro.dev docs, the egress lab and the Kiro 1.6.42 IDE bundle).

- **The workspace pod is the network source of the AI traffic, with the code
  context in it.** Connector control traffic (exec, port-forward) runs desktop
  → API server; REH download, sign-in, agent requests, profile and telemetry
  run pod → Kiro/AWS hosts. Egress controls and DLP for Kiro belong on the
  cluster, not only on the developer's laptop. MEASURED for the hosts, INFERRED
  for content.
- **Kiro publishes a firewall allowlist** (kiro.dev "Firewalls, proxies, and
  data perimeters"). All six hosts measured in the lab are on it. The same page
  lists hosts the lab did not see: token refresh
  (`prod.us-east-1.auth.desktop.kiro.dev`), a legacy endpoint
  (`q.us-east-1.amazonaws.com`) — both now in
  `cluster/egressfirewall-template.yaml` — plus social-sign-in, Stripe,
  OpenVSX, IAM Identity Center and Frankfurt-profile hosts, which are
  sign-in-method- and region-dependent. DOCUMENTED.
- **Builder ID vs IAM Identity Center.** Free Tier content (prompts, inputs,
  responses, generated code) is used for service improvement **by default**,
  including model training, unless the user opts out; IAM Identity Center is
  automatically opted out of telemetry and content collection. INFERRED
  consequence: a Builder ID pilot sends code context to AWS under consumer
  terms — pilots should use IAM Identity Center (Kiro enterprise) or require
  the opt-out. DOCUMENTED (terms) + INFERRED (consequence).
- **Telemetry settings.** In Kiro 1.6.42 the switches are
  `telemetry.dataSharingAndPromptLogging.usageAnalyticsAndPerformanceMetrics`
  and `telemetry.dataSharingAndPromptLogging.contentCollectionForServiceImprovement`
  (setting IDs read from the IDE bundle; the docs give only UI labels).
  Whether desktop user settings govern the agent running in the remote window
  is UNVERIFIED. DOCUMENTED / UNVERIFIED.

## UDI 3.31.5 against Kiro's remote-host requirements (updated 2026-12-08)

Checked 2026-12-07 locally with podman (no cluster): the UDI pinned in the
devfile, `registry.redhat.io/devspaces/udi-rhel9@sha256:8e5097ec1feb967b…`,
from the `devspacesoperator.v3.31.5` bundle, run as an arbitrary UID with GID
0. Full detail in
[research/udi-kiro-remote-requirements.md](research/udi-kiro-remote-requirements.md).

| Kiro built-in Remote SSH requirement | UDI 3.31.5 | Result |
|---|---|---|
| Linux x64/ARM64, glibc 2.28 or later | x86_64, glibc 2.34 | PASS |
| `/bin/sh` and `stat which flock tar gzip sha256sum diff find id sort readlink` | all present (plus `wget`, `curl`, `base64`) | PASS |
| At least 4 GiB free on the filesystem holding `$HOME` | image layer only; on a cluster it depends on whether `$HOME` is the container filesystem or a PVC (`persistUserHome`) | CHECK ON CLUSTER |
| `$HOME` owned by the current UID and not group- or world-writable | `/home/user` is `770`, owner `10001`, group `root`; the workspace UID is arbitrary and not the owner | **FAIL** |

Notes:

- The failing home-permission check exists **only in Kiro's built-in remote**
  (`kiro-remote`). The Dev Spaces paths — the `kiro://` handoff via Open Remote
  SSH, and the Connector — use their own server install and do not run it, so
  they are probably unaffected. INFERRED from the extension code; verify on a
  cluster (test-plan items S4, C11).
- OpenShift random-UID images make `/home/user` group-writable by GID 0 on
  purpose, so a `postStart chmod 700 "$HOME"` is a no-op for a UID that does
  not own the folder. Alternatives (untested): point `HOME` at a folder the
  workspace UID creates itself, for example on the `kiro-state` volume, or use
  a custom image.
- The UDI has **no `hostname` binary**; test steps use `uname -n`.
- The built-in remote forwards only Google/GitHub sign-ins to the remote, so a
  Builder ID user signs in again in the remote window (the Dev Spaces Connector
  copies the token itself regardless of sign-in type).

## Verified on a live cluster (2026-10-16)

Tested against OpenShift 4.22.18 with Dev Spaces 3.30.2. The editor exists and
a scripted workspace reaches Running with Kiro attached. (Updated 2026-12-08:
the devfile now pins `udi-rhel9` to the 3.31.5 bundle digest, which also
addresses CRW-11081.)

```
che-incubator/che-code-sshd-kiro/latest   Kiro (desktop) (SSH)   ssh,CLI,vscode,Tech-Preview
```

Editor definition metadata corroborates the AWS blog: `displayName` is exactly
"Kiro (desktop) (SSH)", provider is "Provided by Amazon", repository is
`github.com/kirodotdev/Kiro`, and the main endpoint is port 3400 over HTTPS.

### Four requirements that are not obvious

1. **`spec.routingClass: che`** — not the DevWorkspace Operator default of
   `basic`. The editor's landing page binds to `127.0.0.1:3400`, so it is
   unreachable from outside the pod. Che's routing class injects the
   `che-gateway` sidecar that fronts it. Under `basic` the pod starts, both
   containers go Ready, and the workspace still fails after five minutes with
   *"failed to progress past step 'Waiting for workspace health check to
   become available'"*. Nothing in the symptom points at routing.

2. **Container build capabilities must be disabled.** With
   `disableContainerBuildCapabilities` unset (it defaults to *false*, meaning
   enabled), the pod requests `SETUID`, `SETGID` and
   `allowPrivilegeEscalation`, and admission rejects it under `restricted-v2`
   unless the workspace service account is bound to the `container-build` SCC.
   This is the concrete form of the documented 3.28 known issue *"SSH
   connection to workspaces fails when nested containers are enabled"*
   (CRW-10545).

3. **The namespace must be annotated `che.eclipse.org/username`.** In a
   namespace without it, Che falls back to a URL of the form
   `/<workspace-id>/<endpoint-name>/3400/`. In a properly owned namespace it
   produces the `/<user>/<workspace>/3400/` form the blog documents. Read
   `.status.mainUrl` rather than constructing either.

4. **sshd runs in the development container, not the editor container.**
   `/tmp/sshd.log` lives in `tooling`, listening on `0.0.0.0:2022`;
   `che-code-sshd-kiro-page` only serves the `:3400` landing page on loopback.
   The release notes are right to send you to the dev container.

### Pod composition when it works

| Container | Image | Role |
|---|---|---|
| `tooling` | `udi-rhel9` (now pinned to the 3.31.5 digest) | dev container; runs sshd on 2022 |
| `che-code-sshd-kiro-page` | `code-sshd-rhel9` | serves `127.0.0.1:3400` |
| `che-gateway` | traefik + oauth-proxy | fronts 3400, enforces OAuth |

### Root-caused and fixed: `url=undefined` (updated 2026-12-08)

The `kiro://` link on the landing page carried `url=undefined` on 3.30.2.
Root cause, VERIFIED in [research/kiro-uri-url-undefined.md](research/kiro-uri-url-undefined.md):
the link's `url` parameter is `encodeURIComponent($CHE_DASHBOARD_URL)` from the
`che-code-sshd-kiro-page` container. Only the Dev Spaces dashboard injects that
variable, at DevWorkspaceTemplate creation time; a workspace created with
`oc apply` through `provision.sh` never gets it, and
`encodeURIComponent(undefined)` returns the literal string `"undefined"`. The
consuming extension treats `"undefined"` as a URL, `new URL("undefined")`
throws, and the SSH handoff aborts **before** `oc login` — so it breaks the
SSH path outright.

Fixed in `provision.sh` (commit `4451b65`, plan item S1, backlog #27): it now
injects `CHE_DASHBOARD_URL`, and `CLUSTER_CONSOLE_URL` when known, into every
editor container component, reproducing what the dashboard does. Covered by
offline bats tests.

### What could not be verified from a CLI

The `:3400` endpoint returns **HTTP 403 with an oauth-proxy "Log In" page** to
any non-browser caller, including the workspace owner's bearer token. That is
correct behaviour, not a defect: the gateway wants an interactive browser OAuth
session, which is precisely what Kiro performs. Completing the handshake
requires the actual Kiro desktop client.

Also unverified (still open 2026-12-08): a workspace created **by an ordinary
user** in a user namespace returned 403 **without** the login page, while the
admin-created workspace showed it. The suspected cause is the
`che.eclipse.org/username` namespace annotation. See test-plan item S3.

Also unverified: the workspace must be reachable by a user who can read the
CheCluster. An ordinary developer cannot, so `preflight.sh` and `provision.sh`
currently assume more privilege than a real developer has. See the TODO in
`README.md`.

## Not documented anywhere

Treat these as this repository's own engineering, and expect to own breakage:

1. **Creating a Kiro-attached workspace from a CR instead of the dashboard.**
   `scripts/provision.sh` reads the editor definition ConfigMap, materialises a
   `DevWorkspaceTemplate`, and references it from `spec.contributions`. That
   sequence is inferred from product behaviour. It has no API stability
   guarantee, least of all while the feature is Technology Preview.

2. **The Kiro editor id string.** Not published. The scripts discover it at
   runtime from the cluster rather than hardcoding a guess. Override with
   `KIRO_EDITOR_ID` if discovery picks the wrong one.

3. **Running Kiro on Amazon WorkSpaces.** Entirely outside the published
   architecture, which assumes a local desktop. See `scripts/aws-workspace.sh`.

4. **MCP servers over the SSH session.** `kiro-mcp.md` describes Kiro's own
   `mcp.json` mechanics accurately, and stdio MCP servers will run inside the
   remote container like any other process. Red Hat documents MCP only for
   [Red Hat Developer Hub][rhdh], a different product.

5. **Injecting `CHE_DASHBOARD_URL` / `CLUSTER_CONSOLE_URL` from
   `provision.sh`** (updated 2026-12-08). Reproduces what the dashboard does,
   inferred from dashboard behaviour; no operator guarantee that the variable
   names or injection points stay stable. See the `url=undefined` section above.

6. **The egress allowlist in `cluster/egressfirewall-template.yaml`**
   (updated 2026-12-08). The host list is measured in the local egress lab, not
   published by Red Hat or Kiro; see the egress section above.

## Corrections to the original files

`kiro-openshift-workspace.yaml`, as drafted, would not have worked:

- **`kiro-agent-runtime` sidecar** — delete. Kiro runs on the desktop. An
  `amazonlinux:2023` container running `sleep 30` in a loop does nothing but
  consume 2Gi of your memory quota.
- **`targetPort: 2222`, `protocol: tcp`, `exposure: internal`** — delete. Dev
  Spaces injects its own sshd when the editor contribution is applied; that is
  the `/tmp/sshd.log` the release notes point you at. `exposure: internal` is
  cluster-local anyway and the gateway routes HTTP, so nothing outside the
  cluster could have reached port 2222.
- **`registry.redhat.io/devspaces/ubi9-tooling:latest`** — not a Dev Spaces
  image name. The workspace base image is the Universal Developer Image (UDI).
  `scripts/preflight.sh` prints the tags your cluster actually references; pin
  one rather than tracking `latest`.
- **`schemaVersion: 2.2.0`** — correct, keep.

[rn326]: https://access.redhat.com/documentation/en-us/red_hat_openshift_dev_spaces/3.26/html-single/release_notes_and_known_issues/index
[sol7133751]: https://access.redhat.com/solutions/7133751
[tpscope]: https://access.redhat.com/support/offerings/techpreview
[rhdh]: https://access.redhat.com/documentation/en-us/red_hat_developer_hub/1.10/html-single/interacting_with_model_context_protocol_tools_for_red_hat_developer_hub/index
[blog]: https://aws.amazon.com/blogs/ibm-redhat/cloud-development-meets-agentic-ai-kiro-and-red-hat-openshift-dev-spaces/
