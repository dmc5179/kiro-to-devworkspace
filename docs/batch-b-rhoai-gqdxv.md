# Batch B: Dev Spaces 3.31.5 on rhoai-gqdxv (external OIDC) — approval record

Status: **B1–B4 DONE 2026-12-08** (B2 19:59–20:11Z, revision 12; B3/B4 20:39–20:43Z; dashboard https://devspaces.apps.cluster.example.com, so the `red-hat-openshift-devspaces` redirect URI is unused). Evidence: `docs/evidence/batch-b-rhoai-gqdxv/`. B5 passed; B6 confirmed the Connector can't sign in on external OIDC (see Results). Approved by Dan 2026-12-08. **B1 done 2026-12-08** by the cluster coordinator with Dan's direct confirmation: confidential client `devspaces` (standard flow only, both redirect URIs, default scopes), user `devspaces-user1` (no groups, default roles), client secret in `.devspaces-client-secret.local` (mode 600, gitignored; ends in a newline, which the script strips). Realm `agents` also has an `argocd` client: leave it alone. No slot yet: B2 waits until after another team's OpenShell batch 1 (not started as of B1), must run alone, and B3/B4 follow straight after. Nothing in this batch has run yet. After
approval, B1 goes to the cluster coordinator, then Claude asks it for a quiet slot for B2–B4.

Procedure: Dev Spaces 3.31 "Deploy using an external identity provider"
(`install-proc_installing_dev_spaces_on_openshift_with_keycloak_as_oidc`, OKP). Deviations from the
doc are listed at the end.

- Script: `scripts/devspaces-oidc-install.sh`
- Manifests: `cluster/checluster-oidc.yaml`, `cluster/devspaces-subscription.yaml` (the script
  overrides the namespace, approval and starting CSV)
- Credential: admin kubeconfig (`<admin kubeconfig>`)
- Target guard: `--expect-server https://api.cluster.example.com:6443`

## Steps

| Step | Who | What changes | Cluster-wide effect | Rollback |
|---|---|---|---|---|
| B1 | the cluster coordinator | Keycloak realm **`agents`**: a confidential client `devspaces` and a new non-admin user (see below) | Realm change only | Delete the client and the user |
| B2 | Claude | `authentication.config/cluster`: append audience `devspaces` to `oidcProviders[0].issuer.audiences` (now `[openshift-console, oc-cli, rhoai-gateway]`) | **kube-apiserver rolls out on every control-plane node** (roughly 15–30 min; API calls may briefly fail during the restarts). Needs a quiet slot | `--rollback` removes only that entry (guarded by a JSON-patch `test`), which triggers a second rollout |
| B3 | Claude | New namespace `devspaces-operator` with its own AllNamespaces OperatorGroup; Subscription `devspaces`, channel `stable`, `startingCSV: devspacesoperator.v3.31.5`, **Manual** approval. The script approves the install plan only if it lists nothing but `devspacesoperator.*` and `devworkspace-operator.*` CSVs | Installs the Dev Spaces and DevWorkspace operators (cluster-scoped CRDs, webhooks, CSVs copied to all namespaces) | `--rollback` deletes the subscriptions, CSVs and namespace. CRDs are left in place on purpose |
| B4 | Claude | Namespace `openshift-devspaces`; Secret `devspaces-oidc-client-secret` (key `oAuthSecret`, label `app.kubernetes.io/part-of: che.eclipse.org`; the value is never printed); CheCluster `devspaces` with `networking.auth` for Keycloak, `cookieExpireSeconds: 300`, the Keycloak logout URL, `disableContainerBuildCapabilities: true`, 30 min idling | Dashboard, gateway, plug-in registry pods; a route on `*.apps` | `--rollback` deletes the CheCluster, then the namespace |
| B5 | Dan | Sign in to the dashboard as the new user in a private window | Creates the user's workspace namespace | Delete that namespace |
| B6 | Dan | Kiro → Dev Spaces → Sign In → dashboard URL | None | n/a |

Run order after approval and a slot:

```bash
export KUBECONFIG=<admin kubeconfig>
S=https://api.cluster.example.com:6443
scripts/devspaces-oidc-install.sh --expect-server $S --client-secret-file /dev/null --dry-run   # review
scripts/devspaces-oidc-install.sh --expect-server $S --steps b2                                 # rollout
scripts/devspaces-oidc-install.sh --expect-server $S --steps b3,b4,b5 \
  --client-secret-file ~/workspace/kiro-to-devworkspaces/.devspaces-client-secret.local
# rollback, everything:
scripts/devspaces-oidc-install.sh --expect-server $S --rollback
```

`*.local` is gitignored. The secret file holds only the client secret, which the cluster coordinator
writes there (or hands over another way that doesn't put it in a chat log). The script strips CR/LF
from it.

## B1 spec for the cluster coordinator (realm `agents`)

- Client ID `devspaces`, OpenID Connect, **Client authentication: On** (confidential), standard flow.
- Valid redirect URIs, both of them:
  - `https://red-hat-openshift-devspaces.apps.cluster.example.com/oauth/callback` (what the
    doc's `sed` command yields)
  - `https://devspaces.apps.cluster.example.com/oauth/callback` (what I expect the
    operator's default route host to be for CheCluster `devspaces`; UNVERIFIED). B5 reads
    `.status.cheURL`, and the unused URI is removed afterwards.
- Hand back: the client secret, written to the file above.
- New user, for example `devspaces-user1`: no admin roles or groups, email verified, and a password
  that Dan receives directly. Tokens it gets must carry audience `devspaces`, as the doc's client
  setup produces.

## Safety notes from the read-only checks (2026-12-08)

- `openshift-operators` has other teams' Manual subscriptions with **install plans awaiting approval**. OLM resolves a namespace's subscriptions together, so a Dev Spaces subscription
  there would most likely be put into a plan containing those upgrades. Approving it would break the
  no-upgrades rule. That's why B3 uses its own namespace. The script refuses
  `--operator-namespace openshift-operators` while plans there await approval.
- With Manual approval, Dev Spaces never upgrades itself on this cluster.
- The dry run is reads only: `whoami`, `can-i`, `authentication.config`, install plans. Its output
  for B3/B4 matches the manifests above.

## Expected results

- B2–B5: the dashboard loads after a Keycloak sign-in, and the user's namespace is created. The doc
  supports this from 3.29.
- **B6: expected to fail.** The Connector discovers OpenShift OAuth endpoints from
  `/.well-known/oauth-authorization-server`, which returns 404 here, and has no OIDC path. The exact
  error and the Connector's debug log go in `docs/evidence/`. Either way that is a finding for
  OIDC customers (see `docs/research/cluster-survey-rhoai-gqdxv.md`).
- Also check: `oc` from inside a workspace stops after about 5 minutes (CRW-14511, token not
  refreshed).

## Deviations from the Red Hat procedure

1. The doc deploys with `dsc server:deploy --che-operator-cr-patch-yaml`. We use an OLM Subscription
   plus the same CheCluster fields applied directly (`dsc` isn't installed here).
2. The doc installs the operator into `openshift-operators`. We use `devspaces-operator` because of
   the pending install plans above.
3. Our additions: `disableContainerBuildCapabilities: true` and the idling settings.

## Review by the cluster coordinator (2026-12-08) and changes made

1. **DevWorkspace Operator webhooks are cluster-wide.** Upstream source (`devfile/devworkspace-operator`
   `22cbc85`, `webhook/workspace/validating_cfg.go:42-60`) shows `validate-exec.devworkspace-controller.svc`
   matches `CONNECT pods/exec` with **failurePolicy Fail and no namespace or object selector**. So every
   `oc exec` on the cluster goes through `devworkspace-webhook-server` (2 replicas by default,
   `pkg/config/defaults.go:39`). The pod/service mutating webhook is limited to workspace objects
   (objectSelector on the `devworkspace_id` label, `mutating_cfg.go:75-89`). Both are created at
   runtime by the controller, not by the bundle, and uninstalling the CSV leaves them.
   Changes:
   - after B3, the script waits for the webhook server to be 2/2 ready and saves the live policies
     to `docs/evidence/batch-b-rhoai-gqdxv/dwo-webhooks.tsv`;
   - rollback now follows the removal SOP (OCP 4.22 Web console, "Removing the DevWorkspace Operator",
     linked from Dev Spaces 3.31 "Remove OpenShift Dev Spaces from your cluster"), in this order:
     1. delete the CheCluster and every DevWorkspace/DevWorkspaceRouting while the controllers still run;
     2. delete the user and server namespaces;
     3. delete the subscriptions and CSVs, so nothing recreates the webhooks;
     4. delete the `controller.devfile.io` mutating and validating webhooks **before** the webhook-server
        deployment, service and SA;
     5. delete ClusterRole/Binding `devworkspace-webhook-server`;
     6. delete the four DWO CRDs and `checlusters.org.eclipse.che`, which all have conversion webhooks.

     DWO removal is skipped if `web-terminal` or another DWO subscription exists.
2. **OperatorGroup**: `spec: {}`, which is AllNamespaces, as both CSVs require.
3. **Audiences**: B2 saves the audience list read just before the patch to
   `docs/evidence/batch-b-rhoai-gqdxv/audiences-before-b2.txt`. The patch carries a JSON-patch `test`
   on that exact list. Rollback removes only `devspaces` and then checks the result against the file.
4. **Cluster-scoped objects**:
   - From the bundles (`devspaces-operator-bundle:3.31.5`; DWO `devworkspace-operator.v1.1.1`, bundle
     `sha256:ba02ede1…`, channel `fast`):
     - CRDs `checlusters.org.eclipse.che`, `devworkspaces.workspace.devfile.io`,
       `devworkspacetemplates.workspace.devfile.io` (all three with conversion webhooks),
       `devworkspaceroutings.controller.devfile.io`, `devworkspaceoperatorconfigs.controller.devfile.io`;
     - OLM webhooks `mchecluster.kb.io` and `vchecluster.kb.io` (Fail, CheCluster objects only);
     - ClusterRoles `devspaces-edit`, `devspaces-view`, `devworkspace-controller-{edit,view}-workspaces`,
       `devworkspace-controller-metrics-reader`, plus OLM-generated ClusterRoles and Bindings for the
       `devspaces-operator` and `devworkspace-controller-serviceaccount` service accounts.
   - At runtime:
     - DWO creates `controller.devfile.io` (mutating and validating) and ClusterRole/Binding
       `devworkspace-webhook-server`;
     - che-operator creates ClusterRoles and Bindings named `openshift-devspaces-cheworkspaces-*` and
       others, and ConsoleLink `devspaces`;
     - no SCC is expected (container capabilities stay off), and no OAuthClient on OIDC (UNVERIFIED).

   The exact list comes from a before-B3/after-B4 snapshot saved as
   `cluster-scoped-added-by-b3-b4.txt`. Rollback reports anything left over.

## Results (2026-12-08)

| Step | Result | Evidence |
|---|---|---|
| B1 | Done by the cluster coordinator (client `devspaces`, user `devspaces-user1`); the unused `red-hat-openshift-devspaces` redirect URI was removed after B5 | Coordinator notes |
| B2 | Audience added 19:59Z; kube-apiserver revision 12 on all 3 nodes by 20:11Z; OIDC console sign-in as `devspaces-user1` works | `audiences-before-b2.txt` |
| B3 | Install plan `install-kvjrv` = `devspacesoperator.v3.31.5` + `devworkspace-operator.v1.1.1` only; both Succeeded 20:40Z; other teams' plans untouched; webhook server 2/2; `oc exec` still works cluster-wide | `b3-b5.log`, `dwo-webhooks.tsv` |
| B4 | CheCluster Active 20:43Z; dashboard `https://devspaces.apps.cluster.example.com`; +72 cluster-scoped objects, no SCC or OAuthClient | `cluster-scoped-added-by-b3-b4.txt` |
| B5 | **Pass.** Keycloak sign-in to the dashboard as `devspaces-user1`; namespace `devspaces-user1-devspaces` created; user can create `pods/exec` and `pods/portforward` there (C9 RBAC gate passes) | — |
| B6 | **Fail, as predicted, but for a more specific reason** (see below) | `b6-connector-attempt1-tls.log`, `b6-connector-attempt2-oidc.log` |

First script run aborted at the before-B3 snapshot (no `oauthclient` kind on external-OIDC clusters)
before changing anything; fixed in commit a770652.

### B6: the Connector on an external-OIDC cluster (Connector 0.11.1, Kiro 1.6.42)

**Attempt 1: TLS.** The lab cluster still uses OpenShift's default certificates (`*.apps` signed by
`ingress-operator@…`, the API server by `kube-apiserver-lb-signer`). The Connector rejects them
("self signed certificate in certificate chain") at the console, the API server and the dashboard.
Not OIDC-specific. Workaround that keeps validation on: start Kiro with
`NODE_EXTRA_CA_CERTS=<file with the two cluster CAs>`, which the Connector reads at startup. The CAs
were read from the cluster API (`openshift-config-managed` ConfigMaps `default-ingress-cert` and
`kube-apiserver-server-ca`, trimmed to the two signers). Customer prerequisite: either publicly
trusted certificates, or distribute the cluster CAs to desktops.
`devspaces.certificateValidation.enabled: false` also works, but turns off validation entirely.

**Attempt 2: OIDC.** VERIFIED from the debug log, four attempts:

1. `GET https://api…:6443/.well-known/oauth-authorization-server` returns **404** (no OpenShift OAuth server).
2. Fallback: the Connector follows the dashboard's `/oauth/start` 302. That correctly points at Keycloak's
   `…/realms/agents/protocol/openid-connect/auth?client_id=devspaces…`.
3. The Connector keeps only the **host** of that redirect and builds an OpenShift-OAuth URL:
   `https://keycloak-…/oauth/authorize?client_id=openshift-cli-client&redirect_uri=http://127.0.0.1:<port>/callback&…` (PKCE).
4. Keycloak answers that path with "page not found". The loopback callback is never called, and the
   sign-in ends with `OAuth authentication timed out`.

No workspace was created; the user namespace is the only cluster object B5/B6 produced.

**Conclusion:** the Dev Spaces Connector 0.11.1 can't sign in on an external-OIDC cluster. Dev
Spaces itself works there (B5). The cause is in the Connector's discovery: it assumes the OpenShift
OAuth server's path (`/oauth/authorize`) and client (`openshift-cli-client`). What a fix would need
(INFERRED, for the upstream issue):
- use OIDC discovery (`<issuer>/.well-known/openid-configuration`, issuer taken from the full
  redirect path, not just the host);
- use a public OIDC client with a loopback redirect whose tokens the API server accepts. This
  cluster's realm already has `oc-cli`, which is in the API server's audience list.

Until then, the only connection paths on OIDC clusters are untested: the SSH path, which runs
`oc login` and needs the OIDC exec plugin, or a pasted token or kubeconfig, which the Connector
doesn't accept.
