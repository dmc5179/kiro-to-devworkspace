# Dev Spaces Connector extension (backlog #4)

Researched 2026-12-07 by reading the published VSIX and its source. Nothing here was run against a
cluster or in Kiro.

- Extension: `redhat.devspaces-remote-connector` 0.11.2026120408 on OpenVSX (verified publisher,
  published 2026-12-04, MIT). Display name **"Dev Spaces Local/Remote Support"**. This is the same
  name the AWS blog uses. The SSH-based extension is a different one, `redhat.devspaces-remote-ssh`,
  "Dev Spaces Local/Remote Support - SSH".
- Source: <https://github.com/redhat-developer/devspaces-remote-connector> at commit
  `ff3ab0b4f2dbb842e8f0e68ce3a5828053a5efdb` (pushed 2026-12-07). Line references below are to that
  commit. `R` = `https://github.com/redhat-developer/devspaces-remote-connector/blob/ff3ab0b4f2dbb842e8f0e68ce3a5828053a5efdb`.
- Red Hat docs: Dev Spaces 3.29 Technology Preview, "Connecting to workspaces from a local IDE with
  the Dev Spaces Connector extension" (CRW-10968).

## How it connects (VERIFIED)

It doesn't use SSH. The extension runs on the desktop (`extensionKind: ["ui"]`, `R/package.json#L35`)
and registers a remote authority resolver for the `devspaces` authority (`R/package.json#L31`,
`R/src/extension.ts#L138`). On connect it does the following:

1. It signs in with browser OAuth against the cluster's OpenShift OAuth server and keeps the token
   locally.
2. It finds the workspace pod by the label `controller.devfile.io/devworkspace_id`
   (`docs/architecture.md`, step 2).
3. Through **Kubernetes exec** (`R/src/kubernetes/execHelper.ts#L14`) it downloads and starts the
   IDE's remote extension host (REH) in the dev container. For Kiro the download URL comes from
   product.json `serverDownloadUrlTemplate` =
   `https://prod.download.desktop.kiro.dev/releases/remotes/${commit}/kiro-reh-${os}-${arch}.tar.gz`.
   The download runs **inside the pod** with wget or curl (`R/src/remote/ServerSetup.ts#L556-L559`).
4. It tunnels the IDE to the REH through **Kubernetes port-forward**
   (`R/src/commands/remoteCommands.ts#L270`): a local TCP listener, then the K8s API, then the pod.

`docs/architecture.md` ("Migration History: SSH → K8s Exec") says plainly that v0.6.0+ needs
nothing extra in the pod, works with **any editor** (no `che-code-sshd` editor required), and doesn't
need Remote-SSH.

## What this means for us

| Topic | Implication |
|---|---|
| Editor | The "Kiro (desktop) (SSH)" editor tile, sshd, the `:3400` landing page, the `kiro://` handoff, `url=undefined` and `routingClass: che` for the landing page **don't apply** on this path. A plain workspace with the default editor works. INFERRED from the architecture doc; test on a cluster. |
| Desktop network | The desktop needs to reach the **OpenShift API server** (usually `:6443`) for exec and port-forward, not just the Dev Spaces route over 443. Many corporate networks only expose `*.apps`. **This is a deployment gate.** |
| RBAC | The user needs `pods/exec` and `pods/portforward` in their workspace namespace. The default Dev Spaces user namespace role normally grants these. Verify. The extension waits for RoleBinding `devspaces-user-container-build` during namespace init (setting `devspaces.initialization.roleBindingName`). |
| Pod egress | By default the **pod** downloads the Kiro REH from `prod.download.desktop.kiro.dev`. For restricted or air-gapped clusters: `devspaces.rehDownloadUrl` (mirror), or `devspaces.usePreinstalledServer` plus `devspaces.serverInstallPath` (bake the REH into the image) (`R/src/remote/ServerConfig.ts#L36`). |
| Kiro agent traffic | The REH (and with it the Kiro agent) runs in the pod, so Kiro service calls leave from the cluster. This matches kiro.dev's remote docs. |
| Proposed API | Uses the `resolvers` proposed API (`R/package.json#L39`). Kiro 1.6.42 product.json does **not** allowlist `redhat.devspaces-remote-connector` (it allows `jeanp413.open-remote-ssh`, `kiro.kiro-remote` and others). You must add it to `~/.kiro/argv.json` `"enable-proposed-api": ["redhat.devspaces-remote-connector"]` or launch with `--enable-proposed-api`. |
| Compatibility | `engines.vscode ^1.107.0` (`R/package.json#L16`). Kiro 1.6.42 is based on VS Code 1.145.0. OK. |

## Security finding: Kiro credentials are copied into the pod (VERIFIED)

When the IDE is Kiro, the extension copies the desktop's Kiro sign-in token into the workspace
**by default**:

- The gate is `devspaces.kiroCopyCredentials` (default `true`, `R/package.json#L412`;
  `R/src/commands/workspaceCommands.ts#L249-L254`). There is also `devspaces.syncKiroIDECredentials`,
  which defaults to true in Kiro (`R/src/util/IDEDetector.ts#L95-L100`) and is checked in
  `R/src/commands/workspaceHelpers.ts#L26`. The README documents only the second name. **To turn
  copying off, set both to false.**
- What is copied: `~/.aws/sso/cache/kiro-auth-token.json` and the matching client-registration file
  (`R/src/commands/workspaceHelpers.ts#L32`), written to `$HOME/.aws/sso/cache/` in the pod with
  mode 600 (`#L56`, `#L69`).
- How: the file is base64-encoded **into the exec command string**
  (`printf '%s' '<b64>' | base64 -d > ...`, `#L56`). Exec command arguments travel in the API request
  URL. INFERRED: they may therefore show up in Kubernetes API audit logs, depending on audit policy
  level, and in the pod's process list while the command runs.
- Where it ends up: `$HOME` in a Dev Spaces workspace is usually on the per-user PVC, so the token
  persists after the session. Anyone with exec rights in that namespace, including cluster admins,
  can read it.

Why it exists: the remote Kiro agent needs a Kiro login to call Kiro services from the pod. The
alternative is the remote window's own sign-in, which kiro.dev documents for Remote SSH. The customer
security review should decide between copying the token and signing in again remotely, and we should
recommend an audit-policy check.

## Open questions for the cluster test

1. Does Connect work with a plain workspace (no Kiro editor) on Dev Spaces 3.31 from Kiro 1.6.42?
2. Can the desktop reach the API server in the target network? If not, the Connector path is out and
   SSH via the `:3400` gateway is the only option.
3. With credential copy off, does the remote Kiro agent prompt for its own sign-in and work?
4. Do exec command arguments (the token) appear in the cluster's API audit log at the default
   `Default` audit profile?
5. Does the REH install work behind an EgressFirewall that allows only
   `prod.download.desktop.kiro.dev` plus the Kiro service endpoints?

## Recommendation (provisional)

Prefer the **Connector** as the primary path to prove. It is newer (TP 3.29), actively maintained
(daily builds), needs no special editor or sshd, and avoids the SSH known issues (nested containers,
UBI 9 sshd CRW-11081, `url=undefined`). Keep the SSH path as the fallback for networks where the
desktop can't reach the OpenShift API server. Before recommending the Connector to a customer,
resolve the credential-copy behavior above.
