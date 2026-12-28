# AGENTS.md: kiro-to-devworkspaces

Instructions and status for any coding agent (Claude Code, opencode workers, others) working in
this repository. Keep the **Status** and **Backlog** sections current when you finish work.

## Goal

Let a developer use the **AWS Kiro desktop IDE** against an **OpenShift Dev Spaces / DevWorkspace**
workspace. Kiro runs on the desktop; the code, tools and processes run in the cluster. The customer
keeps Dev Spaces' governance (quotas, SCCs, network policy, OAuth, idling, devfile standardization)
and the developer gets Kiro's spec-driven agent.

Kiro never runs in the cluster. It connects to the workspace over SSH tunnelled through the Dev
Spaces gateway (`:3400` landing page, sshd on `2022` in the dev container).

## Layout

| Path | Purpose |
|---|---|
| `scripts/lib.sh` | Shared helpers: CheCluster discovery, editor discovery (`editors-definitions` ConfigMap), UDI listing |
| `scripts/preflight.sh` | Version floor (3.26), editor inventory, known-issue checks |
| `scripts/provision.sh` | Builds a DevWorkspace with the Kiro editor as a contribution, waits for Running, then runs connect.sh |
| `scripts/connect.sh` | Verifies pod, sshd, che-gateway, `.status.mainUrl`; prints the connection URL |
| `scripts/aws-workspace.sh` | Optional Amazon WorkSpaces desktop to run Kiro from (unsupported path) |
| `devfile/kiro-workspace.devfile.yaml` | Workspace devfile; UDI pinned by digest from the 3.30.2 bundle |
| `docs/findings.md` | What Red Hat documents vs. what this repo infers; live-cluster findings |
| `kiro-openshift-workspace.yaml`, `kiro-mcp.md` | Original drafts, kept for reference (the YAML is wrong; see findings.md) |
| `kiro-ide-install/install.sh` | Untracked: installs Kiro desktop on Linux from the stable metadata feed |
| `*.pdf` | AWS blog post, saved reference (gitignored) |

Background research on positioning (Dev Spaces vs. Kiro vs. Codex demo scenarios):
`~/workspace/redhat-research/devspaces-kiro-codex/overview.md`.

## Conventions

- Bash with `set -euo pipefail`; tools are `oc`, `jq`, `yq` (mikefarah v4). Run `shellcheck` on
  changed scripts and `yamllint -d "{extends: default, rules: {line-length: disable}}"` on YAML.
- Discover cluster values at runtime (editor id, UDI digests, Dev Spaces namespace); don't hardcode.
- Read `.status.mainUrl`; never construct the workspace URL.
- `kubeconfig` and `*.local` are gitignored and hold short-lived test-cluster credentials. Never
  commit them.
- `private/` (gitignored, mode 700) holds local-only notes that must never be published. Read it
  before Jira or security work; never copy its content into tracked files. The repo is public.
- Distinguish in docs between **documented by Red Hat**, **documented by AWS only**, and
  **inferred by this repo**. `docs/findings.md` is the place for that.

## Support status (from official Red Hat docs, checked 2026-12-07 via OKP)

- **Kiro (desktop) (SSH) editor**: Technology Preview since Dev Spaces **3.26** (CRW-9401, release
  notes section 4.1, "Kiro SSH local-to-remote support"). Not GA as of 3.31.5. The VS Code (desktop)
  (SSH) editor, which uses the same mechanism, went TP 3.24 and GA 3.27.
- **Dev Spaces Connector extension**: Technology Preview in **3.29** (CRW-10968). Connects a local
  **Kiro** or VS Code to workspaces with OAuth2, sidebar workspace management and auto-reconnect,
  "without requiring SSH or CLI tools". Published on OpenVSX as `redhat.devspaces-remote-connector`. Evaluated 2026-12-07 (static):
  see `docs/research/devspaces-connector.md`. `docs/findings.md` predates it.
- 3.29 also added a URI handler for local-to-remote SSH (`vscode://redhat.devspaces-remote-ssh`,
  CRW-11426). Kiro's landing page emits the `kiro://redhat.devspaces-remote-ssh?...` equivalent.
- 3.31 added IBM Bob SSH local-to-remote (TP, CRW-11624): the same editor-tile pattern for another
  desktop IDE.
- No Red Hat procedure page exists for Kiro in 3.26–3.31. "Choose and configure your IDE" covers
  only VS Code and JetBrains. The step-by-step procedure is in the AWS blog (27 Apr 2026), which a
  Red Hat Dev Spaces product director co-authored.
- Relevant known issues: nested containers / container run capabilities break SSH (CRW-10545,
  workaround `disableContainerRunCapabilities: true`). **3.30 CRW-11081**: SSH from local IDEs fails
  on UBI 9 based workspaces until you move to the latest UBI 9 image. The Kiro remote extension host
  doesn't install on air-gapped clusters (3.27.1–3.28.2). Kiro 0.8.206 Google sign-in fails; use
  AWS Builder ID.
- No OpenShift Container Platform or DevWorkspace Operator doc describes this; it is a Dev Spaces
  feature only.
- **Jira (CRW), checked 2026-12-08:**

  | Issue | What it says | Status |
  |---|---|---|
  | CRW-10237 | **Kiro editor GA**, removing the TP label from the tile | Closed; fix version **3.32.0.GA**; validated in CRW-14491 |
  | CRW-14596 | Bug, regression: **Kiro SSH local-to-remote fails with Kiro 1.4.121 or newer** (`server did not start successfully` under `~/.kiro-server`); tested on DS 3.32.0 RC with Kiro 1.6.8 | Closed, fixed in 3.32.0.GA (che-code PRs #870/#871). Hit on 3.31.5 with Kiro 1.6.42; workaround `unset LD_LIBRARY_PATH` (see the how-to; posted as a CRW-14596 comment 2026-12-09) |
  | CRW-11858 | Epic: **deprecate the SSH-based local-to-remote workflow** in favour of the direct-connection (Connector) extension | New, fix version 3.x |
  | CRW-13021 | Kiro landing page points users to the SSH-less connection | Done, 3.32.0 |
  | CRW-14198 | `chectl workspace` commands (list, create, connect over SSH, `--auth`), replacing devspaces-cli-connector | 3.32.0 |
  | CRW-14511 | Workspace kubeconfig token not refreshed under external OIDC (`oc` stops after about 5 min) | New |

  **No existing issue covered the Connector on external-OIDC clusters.** The closest was CRW-9763 (Dev Spaces
  external IdP), which is closed. Filed as **CRW-15054** (Feature Request, 2026-12-09); **CRW-15075**
  (clear "not supported" error instead of the broken sign-in) is related. Both New, assigned, no engineering
  comments as of 2026-12-28; the Batch D results were posted on CRW-15054 on 2026-12-28 (comment 20409515). CRW-14596
  is now Closed, fixed in 3.32.0.GA.

## Kiro-side requirements (kiro.dev/docs, checked 2026-12-07)

- **Install only the Kiro IDE.** Kiro CLI is a separate front end that the IDE doesn't need. The SSH
  docs say the remote host needs neither Kiro CLI nor Node.js. IDE Linux support: Ubuntu 24+,
  Debian 13+, Fedora 40+, Arch, Mint 22+, on x86_64 or ARM64.
- **Kiro IDE 1.x has its own Remote SSH** ("Kiro: Connect to Host…", `kiroRemote.*` settings,
  `/docs/ide/remote-development/ssh/`). The Dev Spaces editor and the AWS blog instead assume the
  third-party extensions *DevSpaces Local/Remote Support* (`redhat.devspaces-remote-ssh`) and
  *Open Remote SSH* (`jeanp413.open-remote-ssh`), written for Kiro 0.x. **Resolved (static, 2026-12-07):** the `kiro://` handoff opens
  `ssh-remote+<dwName>`, which only Open Remote SSH resolves (Kiro allowlists it); the built-in remote uses
  `kiro-ssh` and never picks it up. Open Remote SSH downloads Kiro's own REH via product.json. `oc` must be on
  the local PATH. See `docs/research/kiro1x-devspaces-extensions.md`.
- **What Kiro needs on the remote host, which is the workspace pod** (each item needs checking):
  - Linux x64/ARM64, glibc 2.28 or later. UDI on RHEL 9 meets this.
  - At least **4 GiB free** on the filesystem holding `$HOME`. Check against the workspace PVC size
    and the 2Gi `kiro-state` volume in the devfile.
  - **A home directory that other users can't write to.** **UDI 3.31.5 fails this** (`/home/user` is 770,
    owner 10001, group 0; the workspace UID is arbitrary). The check lives only in Kiro's built-in remote, so
    it likely matters only for "Connect to Host", not the Dev Spaces paths. See
    `docs/research/udi-kiro-remote-requirements.md`. Builder ID sign-ins are not forwarded by the built-in
    remote (social sign-ins only).
  - `/bin/sh` and `stat which flock tar gzip sha256sum diff find id sort readlink`.
  - **HTTPS egress from the pod** to Kiro download, auth and service endpoints, with proxy options
    `kiroRemote.httpProxy` and `kiroRemote.httpsProxy`. Kiro documents no air-gapped option, which
    matches the Dev Spaces known issue about air-gapped clusters.
- **Agent work runs on the remote host.** The docs say: "Your files, terminal commands, and Kiro
  agent work run on that host". Kiro service calls may therefore come **from the cluster**, not only
  the desktop, which affects egress NetworkPolicy and the data-flow story. The remote window also has
  **its own Kiro sign-in** and chat history.

## Status

### Done

- [x] **Phase 0/1** (2026-10-16): Confirmed the editor ships on OpenShift 4.22.18 / Dev Spaces 3.30.2
      as `che-incubator/che-code-sshd-kiro/latest` ("Kiro (desktop) (SSH)", tags ssh, CLI, vscode,
      Tech-Preview). Fixed editor discovery (iterate ConfigMap keys) and pinned the UDI by digest.
      Commit `dd0ac26`.
- [x] **Phase 2** (2026-10-16): A scripted DevWorkspace reaches Running with Kiro attached, and the
      gateway serves `:3400`. Fixes: `routingClass: che`, search all containers for sshd, use
      `.status.mainUrl`, treat unset container-build capability as blocking. Commit `10ce27f`.
- [x] Confirmed the `:3400` endpoint needs an interactive browser OAuth session (bearer tokens get
      403 plus the oauth-proxy login page). This is expected, so the last step needs the real Kiro client.
- [x] Confirmed the full Kiro desktop IDE (not Kiro CLI) is required. Sign in with an AWS Builder ID
      (free, no AWS account needed). IAM Identity Center is needed only for org subscriptions.
- [x] Wrote a Linux Kiro installer (`kiro-ide-install/install.sh`, untracked).

### Not done / open questions

- [x] **Phase 3, SSH path (2026-12-09, Batch C on rhoai-gqdxv, external OIDC):** Kiro 1.6.42 connected
      as `devspaces-user1` through the landing page link: OIDC `oc` login, port-forward, Kiro server
      start (**only with `unset LD_LIBRARY_PATH` in `~/.sshd_profile`, CRW-14596**), terminal in the pod,
      file edit on the PVC, and the Kiro agent creating and running code in the pod. Findings: the workspace
      idles while connected; the link uses the already-running Kiro's environment. Procedure:
      `docs/howto-kiro-ssh-external-oidc.md`; evidence `docs/evidence/batch-c-ssh-rhoai-gqdxv/`.
- [ ] **Phase 3, Connector path:** sign-in blocked on external-OIDC clusters (Connector 0.11.1; CRW-15054,
      CRW-15075). Dan has ruled out a built-in-OAuth test cluster. **Batch D (2026-12-11 and 2026-12-23)**
      showed that with a valid token everything after sign-in works (list, connect, Kiro server, terminal, agent,
      stop and delete), but a fix also needs token refresh: open connections survive expiry, new calls get 401
      and reconnects fall into the broken sign-in. Also found: the python sample's 1280 MiB container is
      OOMKilled with the Kiro server and agent; UBI images keep `$HOME` off the PVC. Results:
      `docs/evidence/batch-d-connector-oidc/results.md`. The prototype fix (E2) was dropped on 2026-12-28.
- [ ] Unresolved: a workspace created **by an ordinary user** in a user namespace returned 403
      **without** the oauth-proxy login page, while the admin-created workspace showed it. The
      suspected cause is the `che.eclipse.org/username` namespace annotation, but nobody confirmed it.
- [x] Root-caused 2026-12-07 (#5): `url` comes from env `CHE_DASHBOARD_URL` on the `che-code-sshd-kiro-page`
      container, which only the dashboard injects. Our `oc apply` path never sets it, so the link carries the
      string "undefined" and the SSH extension aborts before `oc login` (it **breaks** the SSH path). Fix: #27.
      See `docs/research/kiro-uri-url-undefined.md`.
- [ ] The test cluster (`*.old-cluster.example.com`) is gone, and its DNS no longer resolves. The
      local `kubeconfig` and `.test-user.local` are stale.
- [x] **Dev Spaces 3.31.5 installed on the shared lab cluster rhoai-gqdxv** (external OIDC, Keycloak realm
      `agents`) on 2026-12-08, via Batch B (`docs/batch-b-rhoai-gqdxv.md`; evidence in
      `docs/evidence/batch-b-rhoai-gqdxv/`). Dashboard `https://devspaces.apps.cluster.example.com`;
      test user `devspaces-user1`. Access is an admin kubeconfig
      `<admin kubeconfig>`. Rollback:
      `scripts/devspaces-oidc-install.sh --rollback`.
      **Shared-cluster rules (coordinator: the cluster coordinator):**
      - Every cluster change needs Dan's approval and then a slot from the coordinator, with START and
        DONE notes sent to it.
      - Never touch power state, upgrades, other teams' namespaces and the shared Keycloak, or
        Keycloak realm `agents` (except our own `devspaces` client).
      - Never approve other teams' pending install plans in `openshift-operators`.
      - **The DevWorkspace exec webhook (`validate-exec`, failurePolicy Fail, no selector) now gates every
        `oc exec` on the cluster.** If `devworkspace-webhook-server` (ns `devspaces-operator`) is down, for
        example after a park and resume, `oc exec` fails everywhere: tell the coordinator, and don't scale or
        change the webhook without its go.

## Backlog: TODO

**Focus (updated 2026-12-28): the SSH path works on external OIDC; the Connector path is blocked there at sign-in and token refresh (CRW-15054; Batch D done, E2 dropped). Next: one cluster session for #23 and #24 (spec workflow, limits, EgressFirewall), then #26.** The detailed Phase 3 plan with task IDs C1–C20 (Connector) and S1–S5 (SSH)
is in `docs/phase3-test-plan.md`, which supersedes #13. The table below keeps the cross-cutting items; when a
C/S task closes, mark it in the plan.

Effort: S is under 1 hour, M is a half day, L is a day or more. "opencode" means a delegated worker;
Claude verifies with the done-when check. Update the table as items close.

Local Kiro: the IDE 1.6.42 installer tarball is at
`kiro-ide-install/kiro-ide-1.6.42-stable-linux-x64.tar.gz`. It is 1.x, so it has the built-in
Remote SSH. `*.tar.gz` is gitignored.

### No cluster needed

| # | Task | Effort | Who | Done when |
|---|---|---|---|---|
| 1 | Install Kiro IDE 1.6.42 locally and sign in with an AWS Builder ID. **Installed 2026-12-07** as a normal user in `~/.local/share/kiro` (1.3.11 kept in `~/.local/share/kiro-1.3.11`), `kiro://` handler registered, icons in hicolor 32–512. **Done 2026-12-07:** launched from the menu, signed in with a Builder ID, VS Code extensions imported (check none conflict with the built-in Remote SSH). | S | Dan | Kiro opens and the account shows as signed in |
| 2 | Inspect the UDI image against Kiro's remote-host requirements: `$HOME` permissions (not writable by others), required tools, glibc 2.28 or later — **Done 2026-12-07:** glibc, tools PASS; `$HOME` permissions FAIL; disk needs the cluster. `docs/research/udi-kiro-remote-requirements.md` | S | Claude (needs Dan's registry pull secret) | A results table, pass/fail per requirement, in `docs/` |
| 3 | Find out whether Kiro 1.x works with the Dev Spaces extensions (`redhat.devspaces-remote-ssh`, `jeanp413.open-remote-ssh`) or replaces them with its built-in Remote SSH, and how the `kiro://` handoff is handled — **Done 2026-12-07:** needs Open Remote SSH plus local `oc`; the built-in remote is separate. `docs/research/kiro1x-devspaces-extensions.md` | M | Claude, plus an opencode worker to read the extension source | Answer with file:line or doc citations |
| 4 | Look inside the Dev Spaces Connector extension (TP 3.29) from OpenVSX: auth flow, cluster endpoints, whether it really skips SSH, Kiro 1.x compatibility — **Done 2026-12-07:** K8s exec/port-forward, no SSH; needs desktop access to the API server; copies the Kiro token into the pod by default. Provisional primary path. `docs/research/devspaces-connector.md` | M | Claude | Summary in `docs/findings.md` and a recommended connection method |
| 5 | Find the cause of `url=undefined` in the `kiro://` link, from the upstream che-code sshd landing-page source — **Done 2026-12-07:** `CHE_DASHBOARD_URL` is unset outside the dashboard. `docs/research/kiro-uri-url-undefined.md` | S–M | opencode | Cause with file:line citations |
| 6 | Research the 403 without a login page for workspaces created by ordinary users (che-operator gateway, namespace provisioning, KCS) | M | Claude, plus an opencode `--agent build` worker | A hypothesis and fix to test on the cluster (#20) |
| 7 | Practice the SSH connection locally: UDI plus sshd in podman, connect from Kiro 1.6.42 — **Done 2026-12-08** as the egress lab (plan C5, `egress-lab/`), with Kiro's built-in "Connect to Host" | M | opencode builds the setup; Dan does the Kiro clicks | A Kiro terminal shows the container hostname, and Kiro's remote setup installs |
| 8 | Record the endpoints Kiro's remote agent calls (during #7, through a logging proxy) — **Done 2026-12-08:** `docs/research/kiro-egress.md`; template `cluster/egressfirewall-template.yaml` (not yet tested on a cluster, see #24) | M | Claude | An endpoint list for an egress allowlist |
| 9 | Remove the CheCluster read requirement from the scripts (take the namespace and dashboard URL as settings) | M | opencode | `shellcheck` is clean and #10's tests pass |
| 10 | Offline bats tests with a stub `oc` and saved data (upstream editor definition, DevWorkspace status) — **Partly done:** `test/` has 25 passing tests (stub `oc` for `collect-evidence.sh`, the editor-template transform, `install.sh`); `preflight.sh` and `connect.sh` against saved DevWorkspace status are not covered | M–L | opencode | `bats test/` passes |
| 11 | Write a cluster setup script: Dev Spaces 3.31 operator, CheCluster with `disableContainerBuildCapabilities: true`, htpasswd user, namespace annotation — **Done 2026-12-07** (plan C3, `scripts/cluster-setup.sh`, for clusters with the built-in OAuth server). External-OIDC clusters use `scripts/devspaces-oidc-install.sh` | M | opencode | yamllint and kubeconform pass |
| 12 | Re-pin the devfile UDI to the 3.31 bundle digest (also covers the UBI 9 SSH issue, CRW-11081) — **Done 2026-12-07:** `udi-rhel9@sha256:8e5097ec…` from `devspacesoperator.v3.31.5` | S | Claude (pull secret) | Digest matches `skopeo inspect` of the 3.31 bundle |
| 13 | Write a Phase 3 and value-proof test plan with exact commands and evidence to save (`docs/phase3-test-plan.md`) — **Done 2026-12-07:** `docs/phase3-test-plan.md` (Connector focus) | M | opencode drafts, Claude reviews | Reviewed plan committed |
| 14 | Data-flow and security research: what leaves the pod and the desktop for AWS, telemetry opt-outs, Builder ID vs. IAM Identity Center — **Done 2026-12-08:** `docs/research/kiro-data-flow.md`; Builder ID content may be used for service improvement, IdC is opted out automatically; external IdPs may not sign in by device flow in remote windows (affects #28) | M | Claude (`maas-ask` for summaries) | Section in `docs/findings.md` |
| 15 | Update `docs/findings.md` and the README: 3.29 Connector, CRW-11081, 3.31 status, Kiro 1.x requirements — **Done 2026-12-08** (commit af10bf1) | S | opencode | The key facts appear with citations |
| 16 | Fix and commit `install.sh`: install from the local tarball or a checksum-verified download, add PATH only once — **Done 2026-12-08:** always verifies the openssl signature against a **pinned** Kiro signing-cert fingerprint (`--cert-sha256` when Amazon rotates it; current cert expires 2027-03-26); never edits rc files; `test/install-kiro.bats` (6 tests, including a look-alike cert) | S | opencode | `shellcheck` is clean, and running it twice leaves one PATH line |
| 17 | Draft a note to Dev Spaces PM asking about the Kiro GA timeline, the Connector's status, the missing how-to page, and Kiro 1.x support | S | Claude drafts, Dan sends | Sent |
| 27 | In `provision.sh`, inject `CHE_DASHBOARD_URL` (and `CLUSTER_CONSOLE_URL`) into the `che-code-sshd-kiro-page` component of the generated DevWorkspaceTemplate (the `jq` transform), so the `kiro://` link carries a real `url` — **Done 2026-12-08** (plan S1) | S | opencode | `shellcheck` is clean, and the rendered template JSON contains both env vars (offline test with a sample editor devfile) |
| 28 | Security note for the Connector: decide the recommendation on `devspaces.kiroCopyCredentials` and `syncKiroIDECredentials` (token in the pod PVC and possibly the audit log) — test design done (plan C6); final recommendation after C13–C15. **Blocked** with the Connector path on external OIDC (CRW-15054). Batch D ran with `kiroCopyCredentials: false`; the copy path itself remains untested | S | Claude | Recommendation in `docs/findings.md` |

### Cluster needed

| # | Task | Effort | Who | Done when |
|---|---|---|---|---|
| 18 | Get OpenShift with Dev Spaces 3.31; run the setup script (#11) and `preflight.sh` — **Done 2026-12-08** differently: Dev Spaces 3.31.5 on the shared external-OIDC cluster rhoai-gqdxv via Batch B (`scripts/devspaces-oidc-install.sh`); the Kiro (desktop) (SSH) editor is listed in the dashboard | M | Dan orders it; Claude runs the scripts | `preflight.sh` passes and lists the Kiro editor |
| 19 | Provision a workspace as a non-admin user with the least-privilege scripts (#9) | S | Claude | `provision.sh` succeeds without cluster-admin read access |
| 20 | Fix the 403 without a login page for user-created workspaces (#6) | M | Claude | `connect.sh` shows the oauth-proxy login page for the user's workspace |
| 21 | **Phase 3, SSH path:** Kiro 1.6.42 connects through the landing page and `kiro://` handoff — **Done 2026-12-09** on rhoai-gqdxv with the CRW-14596 workaround; see `docs/howto-kiro-ssh-external-oidc.md` | M | Dan at Kiro; Claude watches the cluster | `hostname` in a Kiro terminal is the pod; `/tmp/sshd.log` shows the session; evidence in `docs/evidence/` |
| 22 | **Phase 3, Connector path:** same with the Dev Spaces Connector extension — **Blocked:** Connector 0.11.1 can't sign in on external OIDC (verified, B6; CRW-15054). Dan ruled out a built-in-OAuth test cluster. With a token (Batch D, #31) every step after sign-in passed; see `docs/evidence/batch-d-connector-oidc/results.md` | M | Dan and Claude | Same evidence; methods compared |
| 23 | Kiro agent creates a spec and edits, builds and tests in the pod — **Partly done 2026-12-09:** the agent created and ran a script in the pod (`retry-2026-12-09/agent-proof.txt`); the spec workflow (requirements, design, tasks) is not tested yet | S | Dan | Screenshots and logs saved |
| 24 | Value proofs: CPU and memory limits hold, `restricted-v2` SCC with no escalation, egress NetworkPolicy using the #8 allowlist, idling while connected, `kiro-state` survives a restart — **Partly done 2026-12-09:** the pod ran under `restricted-v2`; the workspace **idled after 30 min while Kiro was connected**; files in `/projects` survived the idle restart. Limits under load and the EgressFirewall are next (one cluster session with #23) | L | Claude runs it (opencode can summarize logs); Dan in Kiro for idling | Each check passes and is recorded per `docs/phase3-test-plan.md` |
| 25 | Optional: behind a proxy or air-gapped (`kiroRemote.httpsProxy`) | L | Claude | Documented result |
| 26 | Final write-up: findings, README and demo script updated with evidence — **Started:** `docs/howto-kiro-ssh-external-oidc.md`, README "Start here" and "Related Jira issues", test-plan results | M | opencode drafts, Claude reviews | Committed |
| 29 | Retest the SSH path on Dev Spaces **3.32** (Kiro GA, CRW-14596 fix, landing page pointing to the no-SSH connection) without the workaround | M | Dan and Claude | Needs a cluster that may be upgraded (rhoai-gqdxv allows no upgrades) |
| 30 | Have someone follow `docs/howto-kiro-ssh-external-oidc.md` from scratch and fix the gaps | S | Dan finds a volunteer | Kiro connects using only the how-to |
| 31 | **Batch D:** evidence and a prototype for CRW-15054 (Connector on external OIDC): token seeding to show whether sign-in is the only blocker and how expiry behaves, then a patched Connector using the kubeconfig with an exec plugin. Plan: `docs/batch-d-connector-oidc-plan.md`; local-only steps in `private/`. **Done:** E0 and E1 on 2026-12-11 and 2026-12-23 (`docs/evidence/batch-d-connector-oidc/results.md`, commit f7872f9); results posted on CRW-15054 (comment 20409515, 2026-12-28). **E2 (prototype) dropped** on 2026-12-28; the design is left to engineering | M | Claude (prep, prototype), Dan at Kiro, coordinator slot | Results table and prototype result recorded; CRW-15054 comment drafted for Dan |

Optional, unprioritized: MCP servers over the remote session (`kiro-mcp.md`); the Amazon WorkSpaces
desktop path (`scripts/aws-workspace.sh`, unsupported).
