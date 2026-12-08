# Batch B: Dev Spaces 3.31.5 on rhoai-gqdxv (external OIDC) — approval record

Status: **approved by Dan 2026-12-08**; B1 spec sent to the cluster coordinator, slot requested. Nothing in this batch has run yet. After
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
