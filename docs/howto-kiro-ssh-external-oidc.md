# How to: connect Kiro to an OpenShift Dev Spaces workspace over SSH (external-OIDC cluster)

This is the procedure that worked on 2026-12-09 on OpenShift 4.22.18 with external OIDC (Red Hat build
of Keycloak), Dev Spaces 3.31.5 and Kiro IDE 1.6.42 on Fedora. Evidence:
`docs/evidence/batch-c-ssh-rhoai-gqdxv/retry-2026-12-09/`.

Status labels used below:

- **Red Hat**: in the Dev Spaces documentation.
- **Tested here**: not documented by Red Hat; we did it and it worked.
- **Workaround**: needed until the bug is fixed upstream.

The Kiro (desktop) (SSH) editor is **Technology Preview** in Dev Spaces 3.26–3.31 (GA is planned for
3.32, CRW-10237). Red Hat publishes no step-by-step page for Kiro; the closest is the AWS blog
(27 Apr 2026). The Dev Spaces Connector extension (the no-SSH alternative) **can't sign in on
external-OIDC clusters** (Connector 0.11.1); see `docs/batch-b-rhoai-gqdxv.md`, section B6.

## How it fits together

```
 Desktop                                         OpenShift
 ┌───────────────────────────────┐               ┌──────────────────────────────────┐
 │ Kiro 1.x                      │               │ workspace pod (namespace <user>-devspaces)
 │  + redhat.devspaces-remote-ssh│ oc port-forward│  ├─ universal-developer-image   │
 │  + jeanp413.open-remote-ssh   │══════════════▶│  │    └─ sshd :2022 ─ Kiro server │
 │ oc (OIDC exec plugin)         │  (API :6443)  │  ├─ che-code-sshd-kiro-page :3400│
 │ browser: dashboard + Keycloak │               │  └─ che-gateway                  │
 └───────────────────────────────┘               └──────────────────────────────────┘
```

The landing page (`:3400`) shows a `kiro://` link. Kiro's DevSpaces extension then runs `oc whoami`
(and `oc login` if that fails), starts `oc port-forward` to sshd in the pod, writes an SSH host entry
to `~/.ssh/devspaces.conf`, and opens an `ssh-remote+<workspace>` window that Open Remote SSH
resolves. Open Remote SSH installs Kiro's server in `~/.kiro-server` in the pod.

## Part 1: cluster administrator (once per cluster)

1. **Install Dev Spaces 3.31 for external OIDC** (Red Hat: "Deploy using an external identity
   provider"). What we ran, with our deviations, is `scripts/devspaces-oidc-install.sh` and
   `docs/batch-b-rhoai-gqdxv.md`:
   - A confidential Keycloak client `devspaces` with redirect URI
     `https://<dashboard host>/oauth/callback`; add `devspaces` to the cluster's OIDC audiences.
   - CheCluster with `networking.auth` pointing at the IdP and `disableContainerBuildCapabilities: true`
     (`cluster/checluster-oidc.yaml`).
2. **Make sure developers can run `oc` against the cluster with OIDC** (Red Hat, OpenShift
   external-OIDC docs): the cluster needs a public client for the CLI (ours is `oc-cli`) whose tokens
   the API server accepts as an audience.
3. **Self-signed certificates only:** give developers the CA bundles for the API server and the
   ingress. With publicly trusted certificates, skip this.
   ```bash
   # API server CA (kube-apiserver-lb-signer) plus ingress CA; this configmap is in every namespace
   oc get configmap kube-root-ca.crt -n openshift-config -o jsonpath='{.data.ca\.crt}' > cluster-ca.pem
   # ingress CA alone
   oc get configmap default-ingress-cert -n openshift-config-managed \
     -o jsonpath='{.data.ca-bundle\.crt}' > ingress-ca.pem
   ```
4. **Egress:** the workspace pod calls Kiro's services directly (the agent runs in the pod). If you
   restrict egress, allow the hosts in `docs/research/kiro-egress.md`.

## Part 2: developer desktop (once)

1. **Install the Kiro IDE 1.x** (not Kiro CLI) and sign in with an **AWS Builder ID**
   (Google sign-in fails in some Kiro versions). On Linux, `kiro-ide-install/install.sh` installs it per
   user and registers the `kiro://` link handler.
2. **Install a current `oc`** that supports `oc login --exec-plugin=oc-oidc` (we used 4.22.18; check
   with `oc login --help | grep exec-plugin`). The DevSpaces extension bundles its own `oc` 4.22.11
   and uses your kubeconfig, so the exec plugin entry must call an `oc` on your PATH.
3. **Install the two extensions** in Kiro (Extensions view, from OpenVSX). Install them in the
   **Default** profile: the remote window opens in that profile.
   - `redhat.devspaces-remote-ssh` (DevSpaces Local/Remote Support)
   - `jeanp413.open-remote-ssh` (Open Remote SSH)
4. **Create a separate kubeconfig for the cluster** with OIDC login (Tested here). Keep it outside git,
   mode 600. Pick a free callback port (8080 is often taken):
   ```bash
   export KUBECONFIG=~/.kube/<cluster>-<user>.kubeconfig
   oc login https://api.<cluster>:6443 \
     --exec-plugin=oc-oidc \
     --issuer-url=https://<keycloak host>/realms/<realm> \
     --client-id=oc-cli \
     --callback-port=8090 \
     --certificate-authority=<path>/cluster-ca.pem \
     --oidc-certificate-authority=<path>/ingress-ca.pem   # last two only for self-signed certs
   chmod 600 "$KUBECONFIG"
   oc whoami        # prints your user name; opens the browser when the token has expired
   ```
   The file stores no token: its exec entry runs `oc get-token`, which caches and refreshes the token.

## Part 3: each session

**Order matters.** The `kiro://` link is handed to whichever Kiro is already running, and Kiro runs
`oc` with that Kiro's environment. If no Kiro is running, the browser starts one with your desktop
session's environment, whose `KUBECONFIG` may point at a different cluster.

1. **Quit every Kiro window.** On Linux, `pgrep -af '/kiro/kiro'` should print nothing.
2. **Refresh your sign-in** in a terminal:
   ```bash
   KUBECONFIG=~/.kube/<cluster>-<user>.kubeconfig oc whoami
   ```
3. **Start Kiro from the same terminal:**
   ```bash
   KUBECONFIG=~/.kube/<cluster>-<user>.kubeconfig kiro
   ```
4. **Create or start the workspace in the dashboard** (`https://<dashboard host>`): choose the editor
   **Kiro (desktop) (SSH)** (Technology Preview) and the "Empty Workspace" sample or a Git URL. Use the
   dashboard, not `oc apply`: the dashboard sets `CHE_DASHBOARD_URL`, without which the link carries
   `url=undefined` and fails (`docs/research/kiro-uri-url-undefined.md`; `scripts/provision.sh` adds it).
5. **Workaround for CRW-14596** (Kiro 1.4.121 or later on Dev Spaces up to 3.31; fixed in che-code PRs
   #870/#871, expected in 3.32). Before you click the link, unset `LD_LIBRARY_PATH` for SSH sessions:
   ```bash
   KUBECONFIG=~/.kube/<cluster>-<user>.kubeconfig
   ns=<user>-devspaces
   pod=$(oc get pod -n "$ns" -l controller.devfile.io/devworkspace_name=<workspace> -o name)
   oc exec -n "$ns" "$pod" -c universal-developer-image -- \
     sh -c 'grep -q "^unset LD_LIBRARY_PATH" ~/.sshd_profile || echo "unset LD_LIBRARY_PATH" >> ~/.sshd_profile'
   ```
   Repeat it **every time the workspace starts**: the pod's start script rewrites `~/.sshd_profile`
   (`/sshd/sshd.start`). Without it, Kiro shows `server did not start successfully`, and
   `~/.kiro-server/.<commit>.log` in the pod shows `GLIBCXX_3.4.30 not found`.
6. **Click the Kiro link** on the landing page and allow the browser to open Kiro. A remote window
   opens; its status bar shows `SSH: <workspace>`. The first connection downloads Kiro's server
   (about 215 MB) into the pod.
7. **Check it:** in the remote window, **Terminal → New Terminal** (`` Ctrl+` ``):
   ```bash
   uname -n; id; echo "LD=${LD_LIBRARY_PATH-unset}"
   ```
   `uname -n` is the pod name and `LD=unset`. Open `/projects` with **File → Open Folder…**.

## Known issues and limits (as of 2026-12-28)

| Issue | Effect | What to do |
|---|---|---|
| CRW-14596 | Kiro's server doesn't start | Step 5 workaround until Dev Spaces 3.32 |
| Idling | The workspace idled after 30 minutes **while Kiro was connected**; the window goes stale and the pod restarts | Keep the dashboard or landing page active, or raise `secondsOfInactivityBeforeIdling`; repeat step 5 after a restart |
| Link launches the wrong Kiro | With no Kiro running, the link starts one with the desktop session's `KUBECONFIG` | Part 3, steps 1–3 |
| Stale sign-in after a crash | An orphaned `oc get-token` keeps the callback port, so new sign-ins fail with `address already in use` | Stop the leftover `oc get-token` process |
| Memory | The Kiro server and agent need about 1 GiB in the dev container on top of the editor. A 1280 MiB container (the devfile python sample) was OOMKilled and the session dropped | Give the dev container at least 4 GiB (`memoryLimit`); the UDI devfile in this repo uses 6 GiB |
| `$HOME` not on the volume | UBI language images set `HOME=/opt/app-root/src`; Dev Spaces persists only `/home/user` and `/projects`, so `~` and Kiro's server folder are lost on restart | Use the UDI, or keep work in `/projects` |
| Wrong user signed in | `oc get-token` reuses the browser's Keycloak session, so `oc whoami` can return a different account than the one that owns the workspace | Sign out of the realm in that browser (`<issuer>/protocol/openid-connect/logout`), delete the stale entry in `~/.kube/cache/oc/`, and run `oc whoami` again |
| Connector on external OIDC (CRW-15054, CRW-15075) | Sign-in fails. In tests with a token, everything after sign-in worked, but sessions can't reconnect once the 5-minute token expires. Its "create workspace" opens the dashboard in the browser, and the first try does nothing if the browser isn't signed in | Use this SSH path ([results](evidence/batch-d-connector-oidc/results.md)) |
| UBI 9 workspaces (CRW-11081) | SSH fails on older UBI 9 images | Use the current UDI |
| Air-gapped clusters | Kiro's server can't download | Not covered here |

## Security notes

- Kiro's agent and its AI service calls run **in the pod**, so code and prompts leave from the cluster.
  With a Builder ID, content may be used for service improvement; IAM Identity Center opts out
  automatically (`docs/research/kiro-data-flow.md`).
