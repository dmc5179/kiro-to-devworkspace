# Kiro remote egress allowlist (task C5)

Measured 2026-12-08 in the local egress lab (`egress-lab/`):

- Image: the 3.31.5 UDI as UID 10001, with `$HOME` set to mode 750.
- Network: the container sits on a podman `--internal` network, so all outbound traffic is forced
  through a squid proxy. Direct egress and external DNS were verified blocked.
- Client: Kiro IDE 1.6.42 on Fedora 44, built-in Remote SSH ("Kiro: Connect to Host…").
- Session: AWS Builder ID sign-in in the remote window. The agent created `hello.txt`.

## Hosts contacted from the workspace (remote side)

| Host | Port | Requests | When | Purpose (INFERRED from name and timing) |
|---|---:|---:|---|---|
| `prod.download.desktop.kiro.dev` | 443 | 1 | On first connect | Kiro REH download (`kiro-reh-${os}-${arch}.tar.gz` by commit; product.json `serverDownloadUrlTemplate`) |
| `oidc.us-east-1.amazonaws.com` | 443 | 2 | Sign-in | AWS SSO OIDC: Builder ID client registration and token |
| `app.kiro.dev` | 443 | 3 | Sign-in | Kiro sign-in web app |
| `management.us-east-1.kiro.dev` | 443 | 25 | Through the session | Kiro profile and management API |
| `runtime.us-east-1.kiro.dev` | 443 | 10 | Agent use | Kiro agent runtime (model calls) |
| `telemetry.us-east-1.kiro.dev` | 443 | 16 | Through the session | Telemetry |

Raw report: `egress-lab/logs/report.md` (gitignored). The template now holds these hosts:
`cluster/egressfirewall-template.yaml`.

## Findings

1. **Model traffic leaves from the workspace, not the desktop.** `runtime.us-east-1.kiro.dev` was
   reached through the pod's proxy while the agent worked. Customer network and security reviews need
   to treat the **cluster** as the source of AI-service traffic, with code context in it.
3. **Region-specific endpoints.** Every service host is `us-east-1`, matching a Builder ID sign-in.
   IAM Identity Center or another Kiro region would likely use different `oidc.<region>` and
   `*.<region>.kiro.dev` hosts. Re-measure for the customer's sign-in method. UNVERIFIED.
4. **Footprint.** After the agent ran, the REH used about **1.3 GiB RSS across 9 Node processes**
   under `~/.kiro-ssh/<commit>/`. Size workspace memory limits accordingly (the devfile's 6Gi limit
   is fine; a 2Gi limit would be tight). C16 measures this on the cluster.
5. **Install folder.** Kiro's built-in remote installs into `~/.kiro-ssh/`. The Connector is expected
   to use `~/.kiro-server/` (product.json `serverDataFolderName`); confirm in C12.
   `scripts/collect-evidence.sh` should record both.
6. **The UDI has no `hostname` binary.** Use `uname -n` in test steps.

## Not covered

- The Connector's own traffic: desktop to API server, exec and port-forward. It doesn't leave the pod.
- DNS: resolved by podman's resolver and not proxied. EgressFirewall `dnsName` rules handle DNS on
  OVN-K.
- Kiro features not exercised: MCP servers, extension marketplace (OpenVSX) installs inside the
  remote, Git hosting. Each adds hosts.
- Telemetry opt-out: test whether blocking `telemetry.*` breaks anything before recommending it.
