# Kiro 1.x vs. the Dev Spaces SSH extensions: what the `kiro://redhat.devspaces-remote-ssh` handoff actually does

Date: 2026-12-07. Static analysis only — the downloaded VSIXes were unpacked and read, never executed;
the Kiro IDE was not launched. Method: read the TypeScript source of
`redhat-developer/devspaces-remote-ssh` (GitHub `main`), unpacked the published VSIX
(0.7.2026112508 from OpenVSX) and compared, and grepped Kiro 1.6.42's installed files under
`~/.local/share/kiro/resources/app/`. Every claim is tagged **VERIFIED** (I read the
cited line) or **INFERRED** (deduced, not directly observed). Downloads: `/tmp/kiro-ext-research/`.

## 1. What `redhat.devspaces-remote-ssh` does

Source: `https://github.com/redhat-developer/devspaces-remote-ssh` (exists, active — pushed
2026-12-07, default branch `main`) — **VERIFIED** via GitHub API. The VSIX on OpenVSX
(`redhat.devspaces-remote-ssh` 0.7.2026112508, 2026-11-25) has `repository:
https://github.com/redhat-developer/devspaces-remote-ssh.git` — **VERIFIED** from
`/tmp/kiro-ext-research/latest.json`. The compiled `out/*.js` in the VSIX matches the `src/*.ts`
on GitHub (same logic; line citations below use the `src/` files, which I fetched).

Activation and URI handler:

- `package.json:23-25` — `activationEvents: ["onView:remoteTargets", "onUri"]`; there is **no**
  `contributes.uriHandler` — it registers the handler in code: `src/extension.ts:28`
  (`vscode.window.registerUriHandler({ async handleUri(uri) { await handleVSCodeURI(uri); } })`).
  **VERIFIED**.
- URI scheme routing: Kiro's `product.json:39` sets `"urlProtocol": "kiro"`, so the landing page's
  `kiro://...` link is the native scheme of the running IDE. The extension's `devspaces.connect.cluster`
  command accepts a pasted URI when it starts with `<product.urlProtocol>://redhat.devspaces-remote-ssh`
  (`src/extension.ts:52-53`). **VERIFIED** (both lines read).

Parameters read from the URI query string — `src/uri-handler.ts:18-23` **VERIFIED**:

| Param | Meaning | Line |
|---|---|---|
| `namespace` | OpenShift project of the DevWorkspace | uri-handler.ts:18 |
| `podName` | workspace pod running sshd | uri-handler.ts:19 |
| `dwName` | DevWorkspace name (used as SSH `Host` alias) | uri-handler.ts:20 |
| `userName` | remote SSH user | uri-handler.ts:21 |
| `key` | base64 private key from the landing page | uri-handler.ts:22 |
| `url` | dashboard URL, used to find the cluster API | uri-handler.ts:23 |

Then it does all of the following locally, before any remote-SSH extension is involved
(all **VERIFIED** by reading `src/uri-handler.ts`):

1. Validates the params against DNS/username patterns (`uri-handler.ts:14-16`, `:30`, `:98`).
2. Decodes the base64 key (`uri-handler.ts:37-39`) and writes it to a key file `${podName}.key`
   (`uri-handler.ts:59`; `src/utils/io.ts:18` `writeKeyFile`).
3. Resolves the OpenShift API URL from the dashboard URL and runs `oc login`
   (`uri-handler.ts:39`, `:46`; `src/utils/cluster.ts:44` `callOcLogin`, `:174` `getOpenShiftApiURL`).
4. Appends an SSH host entry to `~/.ssh/devspaces.conf` (`uri-handler.ts:50`, `:63`) and makes sure
   `~/.ssh/config` contains `Include devspaces.conf` (`uri-handler.ts:64`;
   `src/utils/io.ts:72` `ensureDevspacesConfigIncluded`, `Include` handling at `io.ts:79-100`).
   The entry is (`src/utils/cluster.ts:230-238`): `Host <dwName>`, `HostName 127.0.0.1`,
   `Port <localPort>`, `User <userName>`, `IdentityFile ...`, `IdentitiesOnly yes`. **VERIFIED**.
5. Starts `oc port-forward -n <namespace> <podName> <port>:2022` (`src/utils/cluster.ts:134`) —
   the remote sshd listens on 2022 inside the pod; the local port is random or reused
   (`uri-handler.ts:53-55`, `:66-72`). **VERIFIED**.

The handoff itself — this is the answer to "which extension/API does it hand off to":

- It does **not** call a command of another extension to connect. It opens a new editor window with
  a remote authority and lets whatever extension registered a resolver for that authority finish the
  connection: `src/uri-handler.ts:91-92` — **VERIFIED**:

  ```ts
  await vscode.commands.executeCommand("vscode.newWindow", {
      remoteAuthority: `ssh-remote+${dwName}`,
  ```

  The same handoff exists in the legacy/paste-URL path (`src/extension.ts:304-305`). **VERIFIED**.

- Which resolver extension is expected is decided at runtime by `getSSHExtension()`
  (`src/extension.ts:135-146`) in priority order: `ms-vscode-remote.remote-ssh` → `'microsoft'`,
  `jeanp413.open-remote-ssh` → `'open'`, `anysphere.remote-ssh` (Cursor) → `'cursor'`. **VERIFIED**.
  The extension only uses this to refresh the right Remote Explorer view
  (`uri-handler.ts:78-89`: `remote-explorer.refresh` / `openremotessh.explorer.refresh` / ...) —
  it never imports or commands the other extension directly. **VERIFIED**.

- Who can resolve `ssh-remote`: `jeanp413.open-remote-ssh` 0.6.2 (OpenVSX latest, 2026-11-14)
  registers exactly that authority — `REMOTE_SSH_AUTHORITY="ssh-remote"` and
  `registerRemoteAuthorityResolver(REMOTE_SSH_AUTHORITY, ...)` in its bundle
  (`/tmp/kiro-ext-research/orsh/extension/lib/extension.js:1`, minified). **VERIFIED**.
  `ms-vscode-remote.remote-ssh` is not published on OpenVSX, so in Kiro (whose gallery is OpenVSX,
  Kiro `product.json:115-122` `extensionsGallery` / `publisherUrl: https://open-vsx.org/namespace`)
  open-remote-ssh is the realistic resolver. **VERIFIED** (product.json lines) /
  **INFERRED** (that no other OpenVSX-published `ssh-remote` resolver is expected — `asbx.remote-ssh`
  and `amazonwebservices.sagemaker-ssh-kiro` are also allowlisted in Kiro, see §3, and are forks
  that use the same `ssh-remote` scheme).

Local-machine prerequisite: this VSIX ships no `oc` binary (file list in
`/tmp/kiro-ext-research/vsix`: only `node_modules/ssh-config`, `out/`, `images/`), and `activate()`
warns and falls back to a system `oc` when the embedded binary is missing
(`src/extension.ts` oc-binary handling + warning string, **VERIFIED** in compiled `out/extension.js:73-80`).
So `oc` must be on PATH locally for the oc-login/port-forward steps. **INFERRED** (from the warning
text; I did not run it).

## 2. Declared dependency on open-remote-ssh?

**No.** Both in the published VSIX (`/tmp/kiro-ext-research/vsix/extension/package.json`) and in the
GitHub `package.json`:

- `extensionDependencies`: absent (null) — **VERIFIED** (`repo-package.json`, jq query returned null;
  the repo file has no such key).
- `extensionPack`: absent — **VERIFIED** (same query).
- Only npm dependency: `"ssh-config": "^5.0.4"` (`repo-package.json:118-120`) — **VERIFIED**.

The dependency is instead a **runtime probe + hard gate**: `validateSSHExtension()`
(`src/extension.ts:147-157`) shows an error and returns false when none of the three SSH extensions
is installed — message: *"The 'Dev Spaces Local/Remote Support - SSH' extension requires the
installation of either Remote - SSH (VS Code) OR Open Remote - SSH (Code-based editors). Without one
of these installed, connecting to a cluster will not be possible."* **VERIFIED**.

Two nuances worth knowing (**VERIFIED** by reading `src/extension.ts`):

- `activate()` registers the URI handler *before* the gate (`:28` vs. `:90-92`), so the `onUri` flow
  still runs (oc login, config writes, port-forward, `vscode.newWindow`) even with no SSH extension
  installed; the failure then happens in the new window, which cannot resolve `ssh-remote+<dwName>`.
- The `devspaces.connect.cluster` command does check `validateSSHExtension()` first and refuses.

## 3. What provides built-in Remote SSH in Kiro 1.6.42

Bundled extension `resources/app/extensions/kiro-remote/` ("Kiro Remote", publisher `kiro`,
version 0.0.1, `private: true`) — its `package.json` is a single line, cited below as
`kiro-remote/package.json:1`. All **VERIFIED** (file read):

- `enabledApiProposals: ["resolvers", "buildQuality", "extensionsAny"]` — it uses the `resolvers`
  proposed API to register remote-authority resolvers.
- `activationEvents` include `onResolveRemoteAuthority:kiro-cloud`, `onResolveRemoteAuthority:kiro-managed`
  and **`onResolveRemoteAuthority:kiro-ssh`**.
- Commands: `kiro.remoteSsh.connect` ("Kiro: Connect to Host…"), `kiro.remoteSsh.addHost`,
  `kiro.remoteSsh.openConfiguration`, `kiro.remoteSsh.close` (enablement `remoteName == kiro-ssh`),
  `kiro.remoteSsh.refresh`, `kiro.remoteSsh.verifyInstallation`.
- Settings (prefix `kiroRemote.*`): `kiroRemote.sshConfigFile` (default: the user's `~/.ssh/config`),
  `kiroRemote.serverDownloadUrlTemplate`, `kiroRemote.httpProxy`, `kiroRemote.httpsProxy`.
- `resourceLabelFormatters` only for authority `kiro-cloud+*`.

Which authority scheme it registers: the minified `dist/extension.js` contains exactly three
`registerRemoteAuthorityResolver(...)` calls, with string constants `sr="kiro-cloud"`,
`ar="kiro-managed"`, `Do="kiro-ssh"` — and **zero** occurrences of the string `ssh-remote`
(`grep -c 'ssh-remote' dist/extension.js` → 0). **VERIFIED**.

`resources/app/product.json` (all **VERIFIED** via `grep -n`):

- `product.json:124-126` and `:129` — `"remote": { "SSH": { "serverDownloadUrlTemplate":
  "https://prod.download.desktop.kiro.dev/releases/remotes/${commit}/kiro-reh-${os}-${arch}.tar.gz" } }`:
  the built-in remote installs Kiro's own remote extension host (`kiro-reh`), not the VS Code server.
- `product.json:132` — `extensionEnabledApiProposals` (the modern key; there is **no**
  `extensionAllowedProposedApi` key anywhere in the file — grep returned nothing). Within it:
  - `product.json:151` — `"jeanp413.open-remote-ssh": ["resolvers", "tunnels",
    "terminalDataWriteEvent", "contribRemoteHelp", "contribViewsRemote"]` — **yes, Kiro explicitly
    allowlists open-remote-ssh to use the `resolvers` API.**
  - `product.json:152` — `"asbx.remote-ssh": ["resolvers", "contribViewsRemote"]`;
    `product.json:153` — `"amazonwebservices.sagemaker-ssh-kiro": ["resolvers", "contribViewsRemote"]`;
    `product.json:154` — `"kiro.kiro-remote": ["resolvers", "buildQuality", "extensionsAny"]`.
  - open-remote-ssh 0.6.2 itself declares only `["resolvers", "contribViewsRemote"]`
    (its VSIX `package.json`) — a subset of what Kiro allows, so the API call is permitted. **VERIFIED**.
  - This allowlist is Kiro's own build config: the public Code-OSS `product.json` (microsoft/vscode
    `main`, fetched) contains none of these four entries. **VERIFIED** for the OSS file; whether
    Microsoft's private stable-build product.json also has them is unknowable and irrelevant here.
- `product.json:217` — `"commit": "6288901a51b6052d20cab8352e289898f9bc2961"`;
  `product.json:232` — `"version": "1.6.42"`. There is **no** `"release"` key (grep found none).
- `product.json:131` — `alwaysEnabledExtensions` lists only `kiro.kiroagent` and
  `kiro.kiro-authentication`; `kiro.kiro-remote` is not forced on (its commands are gated by the
  `kiro.remoteSsh.enabled` context key — value set at runtime, not statically observable). **INFERRED**.

## 4. Conclusion for Kiro 1.6.42

**(a) Yes — the `kiro://` handoff still needs an `ssh-remote` resolver (i.e. open-remote-ssh or a
fork). VERIFIED.** The Dev Spaces extension ends with `remoteAuthority: ssh-remote+<dwName>`; Kiro's
built-in resolves only `kiro-cloud` / `kiro-managed` / `kiro-ssh` and never `ssh-remote`. With
nothing to resolve that authority, the new window cannot connect (the local side — oc login,
`~/.ssh/devspaces.conf`, key file, `oc port-forward` — would still all run).

**(b) The built-in remote is a separate path; the handoff does not use it. VERIFIED by code,
UNTESTED end-to-end.** Two consequences:
- Installing only the Dev Spaces extension without open-remote-ssh will not silently fall back to
  the built-in remote.
- In principle the built-in "Kiro: Connect to Host…" could connect to the *same pod* on its own,
  because it reads `~/.ssh/config` by default (`kiroRemote.sshConfigFile` description), and the
  Dev Spaces extension's `devspaces.conf` hosts are included from there — but that session would
  install `kiro-reh` into the pod (product.json:129) rather than the che-code remote, and must
  satisfy Kiro's remote-host prerequisites (glibc ≥ 2.28, ≥ 4 GiB free in `$HOME`, home not
  group-writable, `stat which flock tar gzip sha256sum diff find id sort readlink`, HTTPS egress;
  kiro.dev/docs/ide/remote-development/ssh, fetched 2026-12-07). **INFERRED** — this is an
  interesting fallback but not what the landing-page link does.

**(c) No direct conflict. VERIFIED (static).** The two resolvers use disjoint authority schemes
(`ssh-remote+*` vs `kiro-ssh` / `kiro-cloud+*`), so both can be installed at once and neither steals
the other's connections. Minor overlaps: both read `~/.ssh/config`, so Dev Spaces hosts appear in
Kiro's built-in SSH host list too (**INFERRED** from the default config setting); and if both paths
are used against the same pod, two different remote servers get installed under `$HOME`.

> **Correction (Claude review, 2026-12-07): the 404 risk below is wrong.** open-remote-ssh picks the
> template as `remote.SSH.serverDownloadUrlTemplate` setting **||** `getServerConfig().serverDownloadUrlTemplate`
> **||** the VSCodium default. `getServerConfig()` returns `serverDownloadUrlTemplate` straight from the
> IDE's `product.json` (minified bundle, `getServerConfig=async function(){...serverDownloadUrlTemplate:e.serverDownloadUrlTemplate...}`).
> Kiro 1.6.42's `product.json` has a top-level
> `"serverDownloadUrlTemplate": "https://prod.download.desktop.kiro.dev/releases/remotes/${commit}/kiro-reh-${os}-${arch}.tar.gz"`
> (it sits next to the `remote.SSH` block at `:124-129`). So open-remote-ssh in Kiro downloads **Kiro's own REH** by commit,
> not VSCodium, and the pod needs HTTPS egress to `prod.download.desktop.kiro.dev`. The original text is kept below for the record.
>
> Also note: the URI's `url` parameter (`uri-handler.ts:23`) is the dashboard URL that this extension uses to find the
> OpenShift API and run `oc login` (`cluster.ts:44`, `:174`). The `url=undefined` seen on the 3.30.2 landing page (backlog #5)
> would therefore break the `oc login` step of this path.

**(d) End-to-end success of the open-remote-ssh path in Kiro 1.6.42 is unknown until tested — with
one specific, statically visible risk.** open-remote-ssh derives the remote server download from
*the running IDE's* `product.json`/version: its `getServerConfig()` reads
`join(env.appRoot, "product.json")` and takes `commit` and `release` from it, plus `vscode.version`
for the version (`/tmp/kiro-ext-research/orsh/extension/lib/extension.js:1`, minified — **VERIFIED**
strings), and its default download template is
`https://github.com/VSCodium/vscodium/releases/download/${version}.${release}/vscodium-reh-${os}-${arch}-${version}.${release}.tar.gz`
(**VERIFIED** in the same bundle). For Kiro that means version `1.6.42` and no `release` field →
the default template would request a VSCodium release `1.6.42.` that does not exist → the server
install likely 404s. **INFERRED** (not executed). Mitigation: open-remote-ssh exposes
`remote.SSH.serverDownloadUrlTemplate` (application scope) accepting `${version}`, `${commit}`,
`${release}`, `${quality}`, `${arch}` (**VERIFIED** from its `package.json` setting description) —
point it at a VSCodium/Code-OSS REH compatible with Kiro's VS Code base. Whether such a server runs
correctly under Kiro's extension host is exactly what the manual test must answer.

### What a manual test must check

1. `oc` on PATH locally (this VSIX bundles none); `devspaces.ssh.log: true` for visibility.
2. Install both extensions from OpenVSX into Kiro 1.6.42 (engines: devspaces ^1.79.0,
   open-remote-ssh ^1.70.2 — both should satisfy Kiro's base; **INFERRED**).
3. Click the landing page `kiro://redhat.devspaces-remote-ssh?...` link → Kiro routes the URI
   (`onUri`) and the "Red Hat OpenShift Dev Spaces" output channel logs
   `Connecting to dwName: ...`.
4. `~/.ssh/devspaces.conf` + `Include` line exist; key file written; `oc port-forward` process
   alive; local port listens.
5. New window opens for `ssh-remote+<dwName>` and open-remote-ssh takes over (SSH to
   `127.0.0.1:<port>` with the written key).
6. Server install on the pod: expect `kiro-reh` from `prod.download.desktop.kiro.dev` (see correction
   in §4); if the pod has no egress, set `remote.SSH.serverDownloadUrlTemplate` to a mirror; confirm the downloaded server actually starts
   in the pod (UDI, restricted-v2 SCC, `$HOME` writability, disk).
7. Success signal: terminal `hostname` = pod name; files editable; Kiro/agent features on the remote.
8. Negative control: disable open-remote-ssh, click the URI again → expect an authority-resolution
   failure (proving the built-in does not pick the handoff up).
9. Optional fallback path: "Kiro: Connect to Host…" against the same host entry → `kiro-reh`
   installs; compare behavior and resource use.
10. Confirm both paths can coexist without port or `$HOME` conflicts.

## Evidence inventory

- Downloads (never executed): `/tmp/kiro-ext-research/` — `devspaces-remote-ssh.vsix` (unpacked in
  `vsix/`), GitHub sources `uri-handler.ts`, `extension.ts`, `cluster.ts`, `io.ts`,
  `repo-package.json`, `readme.md`; `orsh/` (open-remote-ssh 0.6.2 unpacked); `kiro-ssh-docs.html`;
  `vscode-product.json` (Code-OSS main).
- Key file:line citations: `src/uri-handler.ts:18-23,50,59,63-64,91-92`;
  `src/extension.ts:28,52-53,90-92,135-146,147-157,304-305`; `src/utils/cluster.ts:44,134,174,230-238`;
  `src/utils/io.ts:18,72`; repo `package.json:118-120,23-25`; Kiro `product.json:39,115-122,124-126,129,131,132,151-154,217,232`;
  `kiro-remote/package.json:1` and `kiro-remote/dist/extension.js:1` (minified);
  open-remote-ssh `lib/extension.js:1` (minified) and its `package.json` settings block.
- README of the extension confirms the two-extension prerequisite ("Remote - SSH (ms-vscode-remote.remote-ssh)
  for VS Code / Open Remote - SSH (jeanp413.open-remote-ssh) for a Code based editor", README.md:10-11)
  and that Dev Spaces 3.28+ accepts any landing-page URI (README.md:29). **VERIFIED**.
