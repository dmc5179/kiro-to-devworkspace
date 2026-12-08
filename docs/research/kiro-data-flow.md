# Kiro with Dev Spaces: data flow, sign-in methods and telemetry (backlog #14)

2026-12-08. Sources: kiro.dev docs read on 2026-12-08 (linked below), the C5 egress measurement
(`kiro-egress.md`), the Connector analysis (`devspaces-connector.md`) and the Kiro IDE 1.6.42 bundle.
Labels: **DOCUMENTED** (Kiro/AWS docs say so), **MEASURED** (seen in our lab), **INFERRED**,
**UNVERIFIED**.

## What goes where

| Flow | From | To | What | Label |
|---|---|---|---|---|
| Connector control | Desktop | OpenShift API server (:6443) | Kubernetes exec and port-forward; Kiro UI traffic to the REH | DOCUMENTED (Connector source) |
| Credential copy (Connector default) | Desktop | Pod `$HOME/.aws/sso/cache/` | Desktop Kiro token, base64 in the exec command string | DOCUMENTED (Connector source); audit-log exposure tested in C14 |
| REH download | Pod | `prod.download.desktop.kiro.dev` | Kiro remote server tarball | MEASURED |
| Sign-in in the remote window | Pod (and browser on the desktop) | `oidc.us-east-1.amazonaws.com`, `app.kiro.dev` | Builder ID device flow; token written to the pod `$HOME` | MEASURED |
| **Agent requests (prompts, code context)** | **Pod** | `runtime.us-east-1.kiro.dev` | Prompts, file contents the agent reads, responses | MEASURED (host); content INFERRED |
| Profile/management | Pod | `management.us-east-1.kiro.dev` | Profile, settings, entitlement | MEASURED |
| Telemetry | Pod (and desktop) | `telemetry.us-east-1.kiro.dev` | Usage and performance metrics | MEASURED (pod) |
| Inference | Kiro service | Amazon Bedrock, routed across regions | Model calls | DOCUMENTED |

The key point for a customer's security review: **the workspace pod is the network source of the
AI traffic, and the code context in it.** The desktop mainly carries UI and the API-server tunnel.
Egress controls and DLP for Kiro belong on the cluster, not only on the developer's laptop.

## Endpoints: official list compared with the lab

Kiro publishes an allowlist ([Firewalls, proxies, and data perimeters](https://kiro.dev/docs/privacy-and-security/firewalls/)).
All six measured hosts are on it. It also lists hosts we didn't see:

| Host | Kiro doc says | Seen in C5? | In `cluster/egressfirewall-template.yaml`? |
|---|---|---|---|
| `prod.us-east-1.auth.desktop.kiro.dev` | Token exchange, refresh, logout | No | Yes (added 2026-12-08) |
| `q.us-east-1.amazonaws.com` | Legacy, "must still be allowed until deprecated" | No | Yes (added 2026-12-08) |
| `assets.app.kiro.dev` | Application assets | No (likely browser-side) | No |
| `cognito-identity.us-east-1.amazonaws.com`, `*.awswaf.com` | Social sign-in (GitHub CAPTCHA) | No (we used Builder ID) | No; add for Google/GitHub sign-in |
| `billing.stripe.com`, `checkout.stripe.com` | Subscription management, non-IdC users | No | No (desktop browser) |
| `open-vsx.org`, `openvsx.eclipsecontent.org` | Optional, extensions | No | No; add if users install extensions in the remote |
| `github.com`, `raw.githubusercontent.com` | Optional, Powers/MCP | No | No |
| IAM Identity Center hosts (`oidc.<sso-region>.amazonaws.com`, `<id>.awsapps.com`, `portal.sso.<sso-region>.amazonaws.com`, ...) | IdC sign-in | No | No; per customer region |
| `*.eu-central-1.kiro.dev` | Frankfurt profiles | No | No; per customer profile region |

Proxies: the IDE honors `HTTP_PROXY`, `HTTPS_PROXY` and `NO_PROXY` and has a proxy setting. Browser
sign-in goes through the OS network stack and bypasses the proxy (DOCUMENTED, same page). TLS
inspection can cause `read ECONNRESET`; Kiro has a separate compatibility page.

## Builder ID compared with IAM Identity Center

Sources: [Data protection](https://kiro.dev/docs/privacy-and-security/data-protection/),
[Authentication](https://kiro.dev/docs/getting-started/authentication/),
[Concepts](https://kiro.dev/docs/enterprise/concepts/),
[Supported regions](https://kiro.dev/docs/enterprise/supported-regions/),
[Sign-in controls](https://kiro.dev/docs/enterprise/governance/sign-in/). All DOCUMENTED.

| | AWS Builder ID / Google / GitHub (Free Tier, individual) | IAM Identity Center or external IdP via IdC (enterprise) |
|---|---|---|
| Content used for service improvement | **Yes by default** (prompts, inputs, responses, generated code; including model training). User can opt out | **No**; automatically opted out of telemetry and content collection |
| Telemetry | On by default; user can opt out | Off for the user; the admin controls activity-report telemetry |
| Retention after opt-out | Free Tier: inputs kept up to 60 days for abuse detection | Not stated |
| Model-provider retention | Bedrock abuse detection: some models keep traffic up to 30 days, flagged traffic may get human review | Same (it's per model) |
| Where data is stored | US East (N. Virginia) | The Kiro profile region: us-east-1, eu-central-1 or GovCloud |
| Inference regions | Bedrock cross-region routing (US set); some models use **global** routing | Same, by profile geography; global routing for some models |
| Encryption at rest | AWS-owned KMS keys | AWS-owned, or customer managed KMS keys (optional) |
| Sign-in in a remote environment (device flow) | Builder ID, Google, GitHub supported | IdC supported; **external IdP (Okta, Entra) not supported with device flow** |
| Admin controls | None | Console settings; `managed-settings.json` sign-in controls (enforced by the client only, so advisory) |

What this means for Dev Spaces customers (INFERRED):

1. **A pilot with Builder ID sends code context to AWS under consumer terms**, where it may be used for
   service improvement unless every user opts out. Customer pilots should use IAM Identity Center
   (Kiro enterprise), or at least require the opt-out.
2. **External-IdP customers (Okta, Entra through IdC) can't sign in inside the remote window by device
   flow.** For them the Connector's credential copy (`devspaces.kiroCopyCredentials`) may be the only
   way the remote agent gets a token. This conflicts with the provisional C6 recommendation (turn
   copying off). Test in C15 with an IdC identity if one is available. UNVERIFIED.
3. Data residency: an EU customer needs a Frankfurt profile *and* an EU egress allowlist
   (`*.eu-central-1.kiro.dev`), and should note that global-routing models may process outside the EU.

## Telemetry and content settings

Kiro IDE 1.6.42 setting IDs (from `extensions/kiro.kiro-agent/dist/extension.js` and `out/mainImpl.js` in
the install; the docs give only the UI labels):

```jsonc
{
  "telemetry.dataSharingAndPromptLogging.usageAnalyticsAndPerformanceMetrics": false,
  "telemetry.dataSharingAndPromptLogging.contentCollectionForServiceImprovement": false
}
```

The bundle also references `telemetry.dataSharingAndPromptLogging.promptLogging`,
`telemetry.enableTelemetry` and `telemetry.enableCrashReporter`.

**Open question: do desktop user settings govern the agent in the remote window?** The agent runs in the
REH in the pod. In VS Code, user settings apply to the remote extension host unless they're
machine-scoped. I couldn't find these settings' scope in the bundle. UNVERIFIED. Test: in the egress
lab (or C17), set both to false on the desktop, connect, run the agent, and check whether the pod
still reaches `telemetry.us-east-1.kiro.dev`. Content collection can't be seen on the wire. That
needs a statement from AWS or an enterprise (IdC) identity, where it's off server-side.

## Follow-ups

- C15: retest with an IdC identity, which bears on point 2 above.
- C17: start from the template, which now includes the two documented-but-unseen hosts. Try removing
  `telemetry.*` with telemetry off.
- Telemetry-setting scope test (above): small; can run in the local egress lab without a cluster.
