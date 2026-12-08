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
   code; the sign-in failure itself is INFERRED until we try it.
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
