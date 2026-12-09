# Kiro to OpenShift Dev Spaces

> **Start here:** [docs/howto-kiro-ssh-external-oidc.md](docs/howto-kiro-ssh-external-oidc.md) is the
> step-by-step procedure that worked end to end on 2026-12-09 (Kiro 1.6.42, Dev Spaces 3.31.5,
> external-OIDC cluster): SSH path, with a workaround for CRW-14596. The Connector extension below
> can't sign in on external-OIDC clusters.

Scripts to provision an OpenShift DevWorkspace for a local **Kiro** desktop,
and optionally an Amazon WorkSpaces desktop to run the Kiro client from.

Kiro attaches to a workspace one of two ways (updated 2026-12-08). The **Dev
Spaces Connector extension** (`redhat.devspaces-remote-connector`, Technology
Preview since 3.29) connects over Kubernetes exec and port-forward and needs
no Kiro editor tile, sshd or landing page — only desktop access to the
OpenShift API server; it is the primary focus of the test plan. The **Kiro
(desktop) (SSH) editor** (Technology Preview since 3.26, still TP in 3.31.5)
is what the provisioning scripts below set up. The plan for proving both is
[docs/phase3-test-plan.md](docs/phase3-test-plan.md); the comparison table and
the data-flow findings are in
[docs/findings.md](docs/findings.md).

## Architecture

```
  Kiro desktop client                      OpenShift cluster
  ┌────────────────────┐                   ┌──────────────────────────────┐
  │ Kiro               │                   │  Dev Spaces gateway          │
  │  + DevSpaces       │   HTTPS :3400     │    │                         │
  │    Local/Remote    │══════════════════▶│    ▼                         │
  │  + Open Remote SSH │   (SSH tunnelled) │  DevWorkspace pod            │
  │                    │                   │   ├─ dev container (UDI)     │
  │ AWS Builder ID     │                   │   │   └─ sshd ──▶ /tmp/sshd.log
  └────────────────────┘                   │   └─ editor contribution     │
   local laptop, or an                     └──────────────────────────────┘
   Amazon WorkSpaces desktop
```

Kiro runs **on a desktop**, never in the cluster. The workspace needs no sshd
sidecar — Dev Spaces injects one when the Kiro editor definition is applied as
a contribution. The diagram shows the **SSH path**; the Connector path uses
Kubernetes exec and port-forward instead, with no sshd, landing page or editor
tile involved.

## Prerequisites

| | |
|---|---|
| OpenShift Dev Spaces | **3.26+** for the SSH editor tile; **3.29+** for the Connector extension and for external-OIDC clusters |
| Kiro IDE | **Kiro 1.x** desktop on Linux, macOS or Windows, signed in with an **AWS Builder ID** (Kiro CLI is not needed) |
| Kiro extensions | Connector path: `redhat.devspaces-remote-connector` (from OpenVSX). SSH path: DevSpaces Local/Remote Support (`redhat.devspaces-remote-ssh`) plus Open Remote SSH (`jeanp413.open-remote-ssh`) |
| Local tooling | `oc`, `jq`, `yq`; `oc` **on the PATH is required for the SSH path** (`oc login`, `oc port-forward`); plus `aws` for the WorkSpaces script |
| Network | Connector path: desktop → OpenShift API server (`:6443`) and a browser for OAuth. SSH path: desktop → cluster routes (443). Both paths: pod HTTPS egress to the hosts listed in [docs/research/kiro-egress.md](docs/research/kiro-egress.md) |
| Licensing | Dev Spaces is included with OpenShift; Kiro is licensed separately |

## Usage

```bash
oc login https://api.your-cluster.example.com:6443

# 1. Check the cluster can host this, and report cluster-specific values
scripts/preflight.sh

# 2. Provision the workspace and wait for it to come up
scripts/provision.sh --repo https://github.com/org/repo.git --name my-workspace

# 3. Re-print the connection URL and re-run verification at any time
scripts/connect.sh --name my-workspace
```

`provision.sh` chains into `connect.sh` on success, so step 3 is only needed
when reconnecting later.

The devfile pins `udi-rhel9` to the digest from the Dev Spaces **3.31.5**
bundle (updated 2026-12-08), which also covers the UBI 9 SSH known issue
CRW-11081. `preflight.sh` still prints the image tags your cluster references.

### Cluster setup

For a **fresh** OpenShift 4.2x cluster, `scripts/cluster-setup.sh` (run as
cluster-admin; idempotent) does the setup in one command:

```bash
scripts/cluster-setup.sh --dry-run    # review the oc commands first
scripts/cluster-setup.sh              # operator + CheCluster + test user
```

It installs the Dev Spaces operator (stable channel, `redhat-operators`), applies
`cluster/checluster.yaml` (container-build capabilities disabled — required under
restricted-v2 — and 30-minute idle timeouts), adds a non-admin htpasswd test user
without touching existing identity providers, and writes the credentials to
`.test-user.local` (gitignored). The API server audit profile is not changed:
the Default profile already logs request URIs, including exec arguments.

### Optional: Kiro on Amazon WorkSpaces

```bash
scripts/aws-workspace.sh --directory d-1234567890 --user alice
```

Read the header of that script first. Amazon WorkSpaces has **no user-data
hook**, so Kiro cannot be installed at launch. For more than one user, install
Kiro on one desktop by hand, build a custom bundle from it, and launch the rest
with `--bundle`.

## Configuration

Environment variables, all optional:

| Variable | Default | Purpose |
|---|---|---|
| `DEVSPACES_NAMESPACE` | autodetected from the CheCluster | Where Dev Spaces is installed |
| `WORKSPACE_NAME` | `kiro-workspace` | Default `--name` |
| `KIRO_EDITOR_ID` | discovered from the cluster | Override if discovery picks wrong |
| `DEVSPACES_DASHBOARD_URL` | CheCluster `.status.cheURL` | Dashboard URL injected as `CHE_DASHBOARD_URL` into every editor container; without it the `kiro://` handoff link carries `url=undefined` (see `docs/research/kiro-uri-url-undefined.md`) |
| `CLUSTER_CONSOLE_URL` | `oc whoami --show-console` | Console URL injected as `CLUSTER_CONSOLE_URL`; left unset when it cannot be determined |

## Cluster prerequisites

Beyond Dev Spaces 3.26+, two cluster-side settings are required. `preflight.sh`
checks both.

```bash
# 1. Container build capabilities must be off, or workspace pods are rejected
#    by SCC admission (SETUID/SETGID/allowPrivilegeEscalation under restricted-v2).
oc patch checluster devspaces -n openshift-devspaces --type=merge \
  -p '{"spec":{"devEnvironments":{"disableContainerBuildCapabilities":true}}}'

# 2. The workspace namespace must be owned by the connecting user, or the
#    friendly /<user>/<workspace>/3400/ URL is not generated.
oc annotate namespace <ns> che.eclipse.org/username=<user>
```

> **Known limitation.** `preflight.sh` and `provision.sh` read the CheCluster
> to discover the Dev Spaces namespace, version, and dashboard URL. Ordinary
> developers do not have that permission, so today these scripts assume
> elevated access. Fixing this means accepting `DEVSPACES_NAMESPACE` and the
> dashboard URL as plain configuration and skipping CheCluster entirely.

## Troubleshooting

**"Too many authentication failures" after sign-in.** You signed into Kiro with
a Google account. Use an AWS Builder ID — this is a documented defect, not a
misconfiguration.

**Connection hangs.** Check whether nested containers are enabled; there is a
documented incompatibility with the SSH path. `preflight.sh` warns about this.

**Extension host never installs.** Documented as broken on airgapped clusters,
with no published workaround.

**Anything else.** The authoritative log lives inside the workspace:

```bash
oc exec <pod> -c <dev-container> -- cat /tmp/sshd.log
```

**Provisioning breaks after a Dev Spaces upgrade.** Likely the editor
contribution wiring, which is inferred rather than documented. Fall back to
creating the workspace from the dashboard Editor Selector and then running
`connect.sh`.

## Related Jira issues

Public issues in the Red Hat OpenShift Dev Spaces (CRW) project, as of 2026-12-09.

| Issue | What it covers | Status |
|---|---|---|
| [CRW-14596](https://redhat.atlassian.net/browse/CRW-14596) | Kiro SSH local-to-remote fails with Kiro 1.4.121 or newer (`server did not start successfully`) | Closed, fixed in 3.32.0.GA. The `unset LD_LIBRARY_PATH` workaround for 3.31.x is in a comment there and in the [how-to](docs/howto-kiro-ssh-external-oidc.md) |
| [CRW-15054](https://redhat.atlassian.net/browse/CRW-15054) | Dev Spaces Connector can't sign in on clusters that use external OIDC authentication (feature request from this work) | Open |
| [CRW-10237](https://redhat.atlassian.net/browse/CRW-10237) | Kiro editor GA (Technology Preview label removed) | Fixed in 3.32.0.GA |
| [CRW-11858](https://redhat.atlassian.net/browse/CRW-11858) | Epic: deprecate the SSH-based local-to-remote workflow in favour of the Connector | Open |
| [CRW-14511](https://redhat.atlassian.net/browse/CRW-14511) | Workspace kubeconfig token not refreshed under external OIDC | Open |

## Layout

```
devfile/kiro-workspace.devfile.yaml   workspace definition (UDI pinned to the 3.31.5 digest; no sshd sidecar)
scripts/lib.sh                        shared helpers, cluster discovery, editor-template transform
scripts/preflight.sh                  version + editor + known-issue checks
scripts/provision.sh                  create DevWorkspace, attach editor, wait
scripts/connect.sh                    verify and print the connection URL
scripts/cluster-setup.sh              one-command cluster setup (operator, CheCluster, htpasswd test user)
scripts/devspaces-oidc-install.sh     install Dev Spaces on an external-OIDC cluster
scripts/collect-evidence.sh           capture pod/SCC/limits/token-presence evidence for a test run
scripts/aws-workspace.sh              optional Amazon WorkSpaces desktop
cluster/                              CheCluster, subscription and EgressFirewall manifests
egress-lab/                           local podman lab that measured the Kiro egress allowlist
test/                                 offline bats tests (stub oc)
docs/findings.md                      what Red Hat documents, and what it doesn't
docs/phase3-test-plan.md              Connector-first Phase 3 test plan (C1–C20, S1–S5)
docs/research/                        per-topic research notes behind findings.md
docs/batch-b-rhoai-gqdxv.md           Batch B approval record for the external-OIDC lab cluster
kiro-ide-install/install.sh           untracked: install the Kiro IDE 1.x on Linux
```
