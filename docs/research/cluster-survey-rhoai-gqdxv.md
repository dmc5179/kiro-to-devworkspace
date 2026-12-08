# Read-only survey: shared lab cluster rhoai-gqdxv (Batch A)

2026-12-08. Read-only: get, list and version calls, plus anonymous `/version` and `/.well-known`.
Used an admin kubeconfig with Dan's approval, coordinated with the cluster coordinator
(START and DONE notes sent). Nothing on the cluster was changed.

| Item | Result |
|---|---|
| OpenShift | 4.22.18 (Kubernetes 1.35.8), AWS, FIPS enabled |
| Network | OVNKubernetes, so EgressFirewall is available for C17 |
| Nodes | 8 workers: 4× m6i.4xlarge (10–29% memory used), 3× m6i.2xlarge (43–54%), 1× g6.2xlarge (69%) |
| Audit profile | `Default`: request URIs are logged at Metadata level (relevant to C14) |
| Dev Spaces / DevWorkspace | Not installed: no CSVs, no Che or DevWorkspace CRDs |
| Catalog | `redhat-operators`, `devspaces` package, channel `stable`, current `devspacesoperator.v3.31.5` |
| API from this desktop | `GET /version` 200 in 0.08 s, so C9's network gate passes from here |
| **Authentication** | **`authentication.config` type `OIDC`** (external Keycloak, realm `agents`; OIDC clients `oc-cli` and `openshift-console`). No OpenShift OAuth server |
| `/.well-known/oauth-authorization-server` | **404** |

Constraints from the coordinating session: never change power state; stay out of other teams' namespaces; never restart the shared Keycloak; no upgrades. A Dev Spaces install needs Dan's
approval and then a slot from that session. Test users are Keycloak realm users, managed with
`scripts/cluster-users.sh` in the cluster team's repo.

## What this means for the plan

1. **The Connector probably can't sign in on this cluster.** Its OAuth flow
   (`src/auth/OAuthFlow.ts`, client `openshift-cli-client`, the `oc login --web` flow) discovers
   endpoints from `<api>/.well-known/oauth-authorization-server`, falling back to the
   `/oauth/start` → `oauth-openshift` redirect (`src/auth/ClusterDiscovery.ts#L292-L323`). Both need
   the built-in OAuth server, which an external-OIDC cluster doesn't have (the endpoint returns 404).
   No OIDC or Keycloak code path exists in `src/auth` at commit `ff3ab0b`. VERIFIED by reading the
   code; the sign-in failure is **VERIFIED on the cluster 2026-12-08** (B6: the Connector builds `<keycloak>/oauth/authorize?client_id=openshift-cli-client`, which returns 404; see `../batch-b-rhoai-gqdxv.md`, Results).
2. **The SSH path's extension probably has the same problem.** `redhat.devspaces-remote-ssh` runs
   `oc login` from the dashboard URL (`src/utils/cluster.ts#L44`). Whether that works on external OIDC
   (which needs `oc login --exec-plugin` / `oc-oidc`) is UNVERIFIED.
3. **Dev Spaces itself supports external OIDC since 3.29** (3.29 release notes, "OpenShift Dev Spaces
   now supports clusters with external authentication"; it was a known issue, CRW-9763, through 3.28).
   It needs a Keycloak client configured in `CheCluster spec.networking.auth`. The coordinating session
   also notes CRW-14511: the kubeconfig token in a workspace isn't refreshed, so `oc` inside a
   workspace stops after about 5 minutes.
4. **`scripts/cluster-setup.sh` doesn't fit this cluster.** It assumes the OpenShift OAuth server and
   htpasswd. Here we'd need `--skip-idp`, Keycloak test users, and CheCluster OIDC auth settings.
5. **FIPS.** The Kiro REH is a Node.js binary downloaded from kiro.dev, not a FIPS-validated build.
   It should run on FIPS nodes, but a customer with FIPS requirements will ask. UNVERIFIED.

## Options

| Option | What | Cost |
|---|---|---|
| A | Install Dev Spaces 3.31 on rhoai-gqdxv with OIDC auth, then test the Connector sign-in to confirm the incompatibility. A useful finding in itself for OIDC customers | Dev Spaces install with a Keycloak client (needs the coordinating session's slot); expect the Connector to fail |
| B | Use a separate cluster with the built-in OAuth server (a fresh RHDP or IPI cluster) for the main Connector proof | Needs a new cluster; `cluster-setup.sh` works as written |
| C | Both: B for the proof, A to document OIDC behavior | Most complete |

## What the official docs say (OKP, checked 2026-12-08)

**Dev Spaces on an external-OIDC cluster is documented and supported** from 3.29. Dev Spaces 3.31
"Deploy using an external identity provider" (`install-proc_installing_dev_spaces_on_openshift_with_keycloak_as_oidc`):

1. Create a confidential `devspaces` client in the Keycloak realm used for OpenShift sign-in (here
   **`agents`**), with redirect URI
   `$(oc whoami --show-console | sed 's|console-openshift-console|red-hat-openshift-devspaces|')/oauth/callback`.
2. **Add `devspaces` to the OpenShift OIDC audiences:**
   `oc patch authentication.config/cluster --type=json -p '[{"op":"add","path":"/spec/oidcProviders/0/issuer/audiences/-","value":"devspaces"}]'`,
   then wait for the **kube-apiserver rollout**. This is a cluster-wide change.
3. `oc create project openshift-devspaces`; Secret `devspaces-oidc-client-secret` (key `oAuthSecret`,
   label `app.kubernetes.io/part-of: che.eclipse.org`).
4. CheCluster patch: `spec.networking.auth.oAuthClientName: devspaces`,
   `oAuthSecret: devspaces-oidc-client-secret`, `gateway.oAuthProxy.cookieExpireSeconds: 300`, and the
   oauth-proxy env `OAUTH2_PROXY_BACKEND_LOGOUT_URL=<issuer>/protocol/openid-connect/logout?id_token_hint={id_token}`.
   Deploy with `dsc server:deploy --platform openshift --che-operator-cr-patch-yaml che-patch.yaml`.

**Connecting a local IDE on an external-OIDC cluster is not documented.** The 3.29 Technology Preview
note for the Connector says only "one-click OAuth2 authentication". There's no Kiro/Connector
procedure page at all. The Connector itself (GitHub `main` at `ff3ab0b`, 2026-12-07) has:

- one sign-in path: OpenShift OAuth with `openshift-cli-client`, endpoints from
  `/.well-known/oauth-authorization-server` or the `oauth-openshift` redirect
  (`src/auth/OAuthFlow.ts`, `src/auth/ClusterDiscovery.ts#L292-L323`);
- no OIDC or Keycloak code, docs, changelog entries or issues (checked all 34 issues);
- no way to paste a token or kubeconfig. Inputs are cluster and API URLs only.

So on this cluster Dev Spaces itself can be installed per the docs, but the Connector's sign-in is
fails (VERIFIED 2026-12-08 in B6; see `../batch-b-rhoai-gqdxv.md`). Before that run it was inferred from code and the 404 seen in the
survey; confirming it needs the install.

## State confirmed with the coordinating session (2026-12-08)

- Dev Spaces / DevWorkspace: nothing installed, in progress or planned; no `openshift-devspaces`
  namespace, no CheCluster CRD.
- Keycloak realm `agents`: a `devspaces` client is almost certainly absent. It can't be listed
  without a Keycloak admin login (the realm was built with kcadm), so confirm before planning on it.
- Audiences: `[openshift-console, oc-cli, rhoai-gateway]`; no `devspaces`; no other change planned.
- Users: The cluster owner is the admin. A non-admin MaaS user exists in realm `agents` (Dan knows the name).
  `scripts/cluster-users.sh` in the cluster team's repo defaults to realm `rhoai`, not `agents`.
- An `openvsx` namespace on the cluster is **not** Dev Spaces; it belongs to another team.
- Other: changes in other teams' namespaces; no operator or node changes. The cluster was parked
  12-05 to 12-08.
