# Why the `kiro://` landing-page URI contains `url=undefined`

Status: research, 2026-12-07. Scope: Dev Spaces **3.30.2**, editor
`che-incubator/che-code-sshd-kiro/latest` ("Kiro (desktop) (SSH)"), landing page served by the
`che-code-sshd-kiro-page` container (image `registry.redhat.io/devspaces/code-sshd-rhel9:3.30`)
on `127.0.0.1:3400` behind the che-gateway.

The landing page generated:

```
kiro://redhat.devspaces-remote-ssh?namespace=...&podName=...&userName=...&dwName=...&key=<base64>&url=undefined
```

Every claim below is tagged **VERIFIED** (the file/line was read: from GitHub at the pinned SHA,
or extracted from the shipped Red Hat images with `podman pull` + `podman image mount`) or
**INFERRED** (reasoned from verified code, not directly observed).

---

## 1. Where the URI is built

The URI is built in the **landing-page server**, `build/scripts/code-sshd-page/server.js` in
`che-incubator/che-code` (the upstream of the `code-sshd-rhel9` image). Two layers:

**Node server (`server.js`)** — renders the page and interpolates the URI into it:

- Upstream `main`, file `build/scripts/code-sshd-page/server.js`, last touched by commit
  [`4865951`](https://github.com/che-incubator/che-code/blob/486595139daf2c15635b6fb31ba9c67378d6e19f/build/scripts/code-sshd-page/server.js#L40):
  - [L40](https://github.com/che-incubator/che-code/blob/486595139daf2c15635b6fb31ba9c67378d6e19f/build/scripts/code-sshd-page/server.js#L40):
    `let encodedUrl = encodeURIComponent(process.env["CHE_DASHBOARD_URL"]);` — VERIFIED
  - [L80–L82](https://github.com/che-incubator/che-code/blob/486595139daf2c15635b6fb31ba9c67378d6e19f/build/scripts/code-sshd-page/server.js#L80-L82):
    the `<a href>`/`<pre>` pair emitting
    `${uriScheme}://redhat.devspaces-remote-ssh?namespace=...&podName=...&userName=...&dwName=...&url=${encodedUrl}`
    — VERIFIED
  - [L132](https://github.com/che-incubator/che-code/blob/486595139daf2c15635b6fb31ba9c67378d6e19f/build/scripts/code-sshd-page/server.js#L132):
    `openDevspacesURI(..., "${encodedUrl}")` — the page auto-opens the link on load — VERIFIED

- **Shipped 3.30 image** (`registry.redhat.io/devspaces/code-sshd-rhel9:3.30`, pulled 2026-12-07;
  podman image ID `0d5fe8374868…`, file `/opt/www/code/server.js`): same logic, one product
  addition — it also emits a `key=<base64url private key>` parameter read from
  `/etc/ssh/dwo_ssh_key` or `/sshd/ssh_client_key`. The `url` construction is identical:
  - L65: `let encodedUrl = encodeURIComponent(process.env["CHE_DASHBOARD_URL"]);` — VERIFIED
  - L102–L103: the anchor/pre emitting `...&key=${encodedKeyMessage}&url=${encodedUrl}` — VERIFIED
  - L174: `openDevspacesURI(..., "${encodedKeyMessage}", "${encodedUrl}")` — VERIFIED
  - Upstream `main` does **not** have the `key` parameter (not in the pinned `server.js`);
    the shipped 3.30 build is a Red Hat dist-git snapshot ahead of/diverging from the public
    `main` snapshot we can see. Exact branch mapping unverified — INFERRED.

**Client helper (`page-utils.js`)** — re-builds the link when clicked:

- Upstream: `openDevspacesURI(scheme, namespace, podName, userName, dwName, encodedUrl)` at
  [L41–L43](https://github.com/che-incubator/che-code/blob/c4da622edba9022c9124f6dc428eaae434d20316/build/scripts/code-sshd-page/page-utils.js#L41-L43),
  template
  `` `${scheme}://redhat.devspaces-remote-ssh?...&url=${encodedUrl}` `` then `window.open(gatewayLink, "_self")`
  — VERIFIED (shipped 3.30 `/opt/www/code/page-utils.js` L41–L42 is the same with the extra
  `encodedKeyMessage` argument — VERIFIED).

**Launch chain** (`/sshd-staging/sshd.init code kiro` → landing page):

- `build/scripts/sshd.init`, commit
  [`4e7d1668`](https://github.com/che-incubator/che-code/blob/4e7d166825c7b441c551cf369e68e83a1e6071de/build/scripts/sshd.init#L20-L31):
  arg 1 = IDE provider, arg 2 = URI scheme, ends with `exec node server.js ${uri_scheme}` — VERIFIED.
  The file inside the shipped 3.30 image (`/sshd-staging/sshd.init`) is byte-identical to this
  upstream version (`diff` clean) — VERIFIED.
- The editor definition passes the arguments. Editor definition
  `che-code-sshd-kiro.yaml`, embedded in the Dev Spaces operator image
  (`registry.redhat.io/devspaces/devspaces-rhel9-operator:3.30`, pulled 2026-12-07, image ID
  `3c6638176bf2…`, path `/tmp/editors-definitions/che-code-sshd-kiro.yaml`; the operator
  materialises these as the `editors-definitions` ConfigMap): component
  `che-code-sshd-kiro-page` (L97–L123) runs `sh -c "/sshd-staging/sshd.init code kiro"`
  (L104–L107) on image `code-sshd-rhel9:3.30` — VERIFIED.

## 2. What `url` is meant to contain, and where it is read from

`url` is meant to be the **OpenShift Dev Spaces dashboard URL** (the `https://devspaces.apps.<cluster-domain>`
origin), URL-encoded. It is read from the **environment variable `CHE_DASHBOARD_URL`** of the
landing-page container — VERIFIED (both upstream `server.js` L40 and shipped L65).

Who is supposed to set that env var: the **dashboard frontend**, at DevWorkspaceTemplate creation
time. In `eclipse-che/che-dashboard`,
`packages/dashboard-frontend/src/services/workspace-client/devworkspace/devWorkspaceClient.ts`
(commit [`04523a6`](https://github.com/eclipse-che/che-dashboard/blob/04523a65e89b106f30d3d2c0ad35f7625b4a2386/packages/dashboard-frontend/src/services/workspace-client/devworkspace/devWorkspaceClient.ts#L226-L263)):

- L243: `const dashboardUrl = window.location.origin;` (i.e. whatever origin the user's browser
  used to reach the dashboard) — VERIFIED
- L226–L276 `addEnvVarsToContainers(...)`: for **every component that has a `container`**, it
  strips and re-adds `CHE_DASHBOARD_URL`, `CHE_PLUGIN_REGISTRY_URL`,
  `CHE_PLUGIN_REGISTRY_INTERNAL_URL`, `CLUSTER_CONSOLE_URL`, `CLUSTER_CONSOLE_TITLE`,
  `OPENVSX_REGISTRY_URL` — VERIFIED
- L211–L218: called on `devWorkspaceTemplateResource.spec?.components` just before
  `DwtApi.createTemplate(...)` — VERIFIED

So in the dashboard-driven flow the page container ends up with
`CHE_DASHBOARD_URL=<dashboard origin>` and the URI is well-formed. The value is *not* a
DevWorkspace attribute and *not* set by the operator:

- `grep`-level code search of `devfile/devworkspace-operator` for `CHE_DASHBOARD_URL` returns
  0 hits; `eclipse-che/che-operator` only has it in minikube test scripts — VERIFIED (GitHub
  code search, 2026-12-07).
- The editor definition for the Kiro SSH editor itself declares **no env at all** for the
  `che-code-sshd-kiro-page` component, and the file contains no `CHE_DASHBOARD_URL` anywhere
  (`grep -c` = 0, both 3.30 and 3.31 operator images) — VERIFIED.

## 3. Why it becomes `undefined` in our case

**Mechanism (VERIFIED as code):** in JavaScript, `encodeURIComponent(undefined)` returns the
four-character string `"undefined"` (argument coerced with `String()`). Ran locally with
`node -e 'console.log(JSON.stringify(encodeURIComponent(undefined)))'` → `"undefined"` — VERIFIED.
So when `CHE_DASHBOARD_URL` is absent from the landing-page container, `server.js` L65
(shipped; upstream L40) produces `url=undefined`, and L102–L103/L174 interpolate it verbatim.
Nothing crashes; the page happily renders and auto-opens a broken link.

**Why `CHE_DASHBOARD_URL` was absent in our pod — most likely cause:**

We created the workspace **outside the dashboard**. `scripts/provision.sh` builds a
DevWorkspaceTemplate from the `editors-definitions` ConfigMap devfile and `oc apply`s a
DevWorkspace with `spec.contributions: [{name: "editor", kubernetes: {name: <template>}}]` plus
the `che-editor` attribute (VERIFIED — provision.sh L57–L129). In that path **nothing injects
`CHE_DASHBOARD_URL`**: the DevWorkspace operator has no such injection (code search: 0 hits,
VERIFIED), the editor devfile has no env (VERIFIED), and the dashboard never runs. The same
structure is what the upstream generator produces,
`devfile/devworkspace-generator` `src/generate.ts` (commit
[`85ea109`](https://github.com/devfile/devworkspace-generator/blob/85ea109fec53860ba10139e10aa8d5424d9e1373/src/generate.ts#L89-L137)):
the editor devfile becomes its own DevWorkspaceTemplate (L89–L94), the DevWorkspace references
it only via `spec.contributions` (L108–L113, L121–L122), and the only emitted DWT is the editor
one (L136–L137). When the **dashboard** creates these objects it post-processes the DWT and
injects the env (section 2); when a human/CI creates them, it doesn't — INFERRED from the
verified code paths (we did not watch a dashboard-created workspace's page container env).

Consistent supporting evidence: the only DevWorkspace we have seen **with** the env vars
populated (upstream che-code launcher test fixture, dogfooding cluster, dashboard-created)
has `CHE_DASHBOARD_URL` on both the injector init container and the main container — VERIFIED
(`launcher/tests/_data/flattened.devworkspace.yaml` L67, L139 on `main`).

**Alternatives considered (lower probability):**

- An older/newer `server.js` variant that reads a differently named env var — excluded: the
  shipped 3.30 image was read directly and reads `CHE_DASHBOARD_URL` at L65 — VERIFIED.
- `getHostURL()` returning `undefined` — that function (`server.js` upstream
  [L172–L179](https://github.com/che-incubator/che-code/blob/486595139daf2c15635b6fb31ba9c67378d6e19f/build/scripts/code-sshd-page/server.js#L172-L179);
  shipped L214–L221) also reads `CHE_DASHBOARD_URL`/`CLUSTER_CONSOLE_URL` and returns
  `undefined` when either is missing, which only degrades the *manual-instructions* section
  (renders `undefined/oauth/token/request`), not the `url` parameter — VERIFIED.

**Fix / workaround:**

1. *Repo-side workaround (recommended):* in `provision.sh`, after extracting the editor devfile
   into the DevWorkspaceTemplate, inject the env into the page component, reproducing what the
   dashboard would do:

   ```json
   {"name":"che-code-sshd-kiro-page","container":{"env":[
      {"name":"CHE_DASHBOARD_URL","value":"https://devspaces.apps.<cluster-domain>"},
      {"name":"CLUSTER_CONSOLE_URL","value":"https://console-openshift-console.apps.<cluster-domain>"}
   ]}}
   ```

   via the existing `jq` transform at provision.sh L65–L76. `CHE_DASHBOARD_URL` fixes `url`;
   `CLUSTER_CONSOLE_URL` additionally fixes the manual section's `oc` download / `oc login`
   links. Values are the CheCluster routes (dashboard origin = what `window.location.origin`
   yields for a dashboard user — VERIFIED at dashboard L243).
2. *DevWorkspace-side alternative (INFERRED, untested):* DWO's flatten gives the parent
   (DevWorkspace) precedence over contribution components of the same name, so declaring a
   container component `che-code-sshd-kiro-page` with the env in the DevWorkspace's own
   `template.components` may also work. More fragile (duplicates the image/command), so
   option 1 is preferred.
3. *Upstream fixes worth filing (INFERRED suggestions):* `server.js` should not emit
   `undefined` (e.g. `process.env["CHE_DASHBOARD_URL"] ?? ""`, or omit the parameter and log a
   warning), and/or the extension should reject the literal `"undefined"` with a message that
   names `CHE_DASHBOARD_URL` instead of the generic "API URL is not valid" error.

## 4. Does the consuming extension use `url`? Yes — and it hard-stops without it

`redhat-developer/devspaces-remote-ssh` ("Dev Spaces Local/Remote Support"), `src/uri-handler.ts`
(commit [`f80f9c2`](https://github.com/redhat-developer/devspaces-remote-ssh/blob/f80f9c2ff581a3bd36424972c19862375f35f446/src/uri-handler.ts#L22-L28)):

- L23: `let dashboardURL = qParams.get('url');` — VERIFIED
- L26–L28: `if (!namespace || !podName || !dwName || !userName || !dashboardURL) { return; }` —
  a missing parameter aborts silently — VERIFIED
- L39–L44: `const apiURL = await getOpenShiftApiURL(dashboardURL); if (apiURL === undefined) {
  showErrorMessage("The API URL does not appear to be valid, and a connection could not be
  established."); return; }` — VERIFIED

Note the subtlety: `url=undefined` is the *string* `"undefined"`, which is truthy, so the L26
guard passes; the failure happens one step later. `getOpenShiftApiURL` in
`src/utils/cluster.ts` (commit
[`3039338`](https://github.com/redhat-developer/devspaces-remote-ssh/blob/30393380247ceabf053262f6972e52084bf0d4ba/src/utils/cluster.ts#L174-L176)) does `new URL(inputURL)` at
[L176](https://github.com/redhat-developer/devspaces-remote-ssh/blob/30393380247ceabf053262f6972e52084bf0d4ba/src/utils/cluster.ts#L176),
which throws for `"undefined"`; the `catch` at
[L224–L226](https://github.com/redhat-developer/devspaces-remote-ssh/blob/30393380247ceabf053262f6972e52084bf0d4ba/src/utils/cluster.ts#L224-L226)
returns `undefined` — VERIFIED.

**What breaks when `url` is undefined:** the handler returns before any of the real work —
no `callOcLogin` (L46), no `~/.ssh/devspaces.conf` host entry (L61–L64), no key file
(L57–L60), no `oc port-forward` process (L66–L72), no `updatePortForwarding` (L89), and no
remote window (L91–L94). The user sees only the "API URL does not appear to be valid" error.
The `key` parameter is wasted too, and since the
[f80f9c2](https://github.com/redhat-developer/devspaces-remote-ssh/commit/f80f9c2ff581a3bd36424972c19862375f35f446)
commit (2026-09-17, "Support establishing connection when no private key file is located") the
key is optional anyway — VERIFIED. The manual path (port-forward + Remote-SSH by hand, page's
"Use Extension: off" section) does not depend on `url` at all and remains usable — VERIFIED
(page HTML does not gate it).

## 5. Kiro vs. VS Code in this code path

- **Scheme selection only.** `sshd.init` receives the scheme as its 2nd argument and passes it
  to `node server.js` ([L20–L31](https://github.com/che-incubator/che-code/blob/4e7d166825c7b441c551cf369e68e83a1e6071de/build/scripts/sshd.init#L20-L31));
  `server.js` defaults to `vscode` and overrides from `process.argv[2]`
  ([L25–L33](https://github.com/che-incubator/che-code/blob/486595139daf2c15635b6fb31ba9c67378d6e19f/build/scripts/code-sshd-page/server.js#L25-L33) upstream;
  shipped L25–L33) — VERIFIED. The Kiro editor definition runs `/sshd-staging/sshd.init code kiro`,
  hence `kiro://…`; the VS Code SSH editor's definition passes `vscode` — VERIFIED for Kiro
  (editor devfile L104–L107), INFERRED that the VS Code variant passes `vscode` by symmetry
  (same Dockerfile/launch chain, editor devfiles not read for that variant).
- **The extension has no Kiro-specific code.** It registers a standard URI handler
  (`vscode.window.registerUriHandler` → `handleVSCodeURI`, `src/extension.ts`
  [L28–L31](https://github.com/redhat-developer/devspaces-remote-ssh/blob/edc470b21768618c04fec693672c7afa6e5d7c43/src/extension.ts#L28-L31))
  which the host editor (VS Code, Kiro, Cursor…) routes to the product's own scheme, and the
  manual "Connect" command explicitly accepts the running product's scheme by reading
  `product.json`'s `urlProtocol`
  ([L49–L54](https://github.com/redhat-developer/devspaces-remote-ssh/blob/edc470b21768618c04fec693672c7afa6e5d7c43/src/extension.ts#L49-L54))
  — VERIFIED. Kiro is a VS Code fork whose product `urlProtocol` is `kiro`, which is what makes
  the handler receive `kiro://…` URIs — INFERRED (not read from Kiro itself here).
- **The `url=undefined` defect is scheme-independent.** Same `server.js`, same
  `encodeURIComponent(process.env["CHE_DASHBOARD_URL"])`; a scripted VS Code (desktop) (SSH)
  workspace would emit `vscode://…&url=undefined` identically — INFERRED (directly follows
  from the verified code; not separately observed).

## How this was verified (method)

- Upstream files read at pinned commits via `raw.githubusercontent.com` and the GitHub REST API:
  `che-incubator/che-code` (`server.js`, `page-utils.js`, `sshd.init`, editor Dockerfile,
  launcher test fixture), `redhat-developer/devspaces-remote-ssh` (`uri-handler.ts`,
  `cluster.ts`, `extension.ts`, commit history), `eclipse-che/che-dashboard`
  (`devWorkspaceClient.ts`, DWT-creation call chain in
  `createWorkspaceFromDevfile.ts`/`helpers.ts`/backend `devworkspaceResources.ts`),
  `devfile/devworkspace-generator` (`generate.ts`).
- **Shipped product bytes**, not just upstream: pulled with the registry pull secret and read
  via `podman image mount`: `devspaces/code-sshd-rhel9:3.30` (landing page JS + `sshd.init`),
  `devspaces/devspaces-rhel9-operator:3.30` (embedded `editors-definitions/che-code-sshd-kiro.yaml`,
  same file the 3.31.5 operator bundles). `diff` of shipped vs. upstream `sshd.init` is clean;
  shipped `server.js`/`page-utils.js` are the upstream files plus the `key` parameter.
- JS semantics checked with `node -e` (`encodeURIComponent(undefined)` → `"undefined"`).
- Not verified: the exact dist-git branch/tag of the 3.30.2 `code-sshd-rhel9` build (not
  public), and the env of a dashboard-created workspace's page container (no cluster; the test
  cluster is gone).

## Bottom line

`url` should be the Dev Spaces dashboard URL, taken from the `CHE_DASHBOARD_URL` env var of the
`che-code-sshd-kiro-page` container. Only the dashboard injects that env (at
DevWorkspaceTemplate creation); our `oc apply`-provisioned workspace never gets it, so
`encodeURIComponent(undefined)` yields the literal `url=undefined`. The extension treats the
truthy string `"undefined"` as a dashboard URL, `new URL("undefined")` throws, and the handler
exits before writing the SSH config, starting the port-forward, or opening the remote window.
Setting `CHE_DASHBOARD_URL` (and ideally `CLUSTER_CONSOLE_URL`) on the editor template's page
component in `provision.sh` should make the `kiro://` link fully functional.
