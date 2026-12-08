#!/usr/bin/env bash
#
# Batch B: install OpenShift Dev Spaces on a cluster that uses external OIDC
# (Keycloak), following Dev Spaces 3.31 "Deploy using an external identity
# provider". See docs/batch-b-rhoai-gqdxv.md for the approval and coordination
# record. Step B1 (the Keycloak `devspaces` client and test user) is done
# outside this script, in Keycloak.
#
#   B2  add the `devspaces` audience to authentication.config/cluster
#       (rolls out kube-apiserver cluster-wide) and wait for the rollout
#   B3  install the Dev Spaces operator (pinned CSV, Manual approval of a plan
#       that contains only Dev Spaces/DevWorkspace CSVs) and wait for it
#   B4  openshift-devspaces namespace, client-secret Secret, CheCluster with
#       networking.auth for Keycloak; wait for chePhase Active
#   B5  print the dashboard URL and the checks to run as the test user
#
# Every mutation is idempotent. --dry-run prints the oc commands instead.
# --rollback undoes B4, then B3, then B2 (in that order).

# shellcheck disable=SC1091  # lib.sh lives next to this script
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly DS_NS="openshift-devspaces"
readonly AUDIENCE="devspaces"
readonly SECRET_NAME="devspaces-oidc-client-secret"
readonly POLL=20
OP_NS="devspaces-operator"
STARTING_CSV="devspacesoperator.v3.31.5"

EXPECT_SERVER=""
CLIENT_SECRET_FILE=""
STEPS="b2,b3,b4,b5"
DRY_RUN=no
ROLLBACK=no

usage() {
  cat >&2 <<'EOF'
Usage: scripts/devspaces-oidc-install.sh --expect-server URL [options]

  --expect-server URL       Required. Abort unless `oc whoami --show-server` equals URL.
  --client-secret-file F    File holding ONLY the Keycloak `devspaces` client secret
                            (required for b4; never printed).
  --steps LIST              Comma list of b2,b3,b4,b5 (default: all).
  --operator-namespace NS   Operator namespace (default devspaces-operator, with its own
                            OperatorGroup). openshift-operators is refused while it has
                            install plans awaiting approval.
  --starting-csv CSV        Pinned CSV (default devspacesoperator.v3.31.5).
  --dry-run                 Print mutating oc commands instead of running them.
  --rollback                Remove B4, B3, B2 (CheCluster+namespace, operator, audience).
  -h, --help
EOF
}

while (( $# )); do
  case "$1" in
    --expect-server)      EXPECT_SERVER="${2:?}"; shift 2 ;;
    --client-secret-file) CLIENT_SECRET_FILE="${2:?}"; shift 2 ;;
    --steps)              STEPS="${2:?}"; shift 2 ;;
    --operator-namespace) OP_NS="${2:?}"; shift 2 ;;
    --starting-csv)       STARTING_CSV="${2:?}"; shift 2 ;;
    --dry-run)            DRY_RUN=yes; shift ;;
    --rollback)           ROLLBACK=yes; shift ;;
    -h|--help)            usage; exit 0 ;;
    *)                    usage; die "unknown argument: $1" ;;
  esac
done
[[ -n "$EXPECT_SERVER" ]] || { usage; die "--expect-server is required"; }

require_tools oc jq yq

# Mutating calls go through `run`; reads always run for real.
run() {
  if [[ "$DRY_RUN" != yes ]]; then "$@"; return; fi
  info "[dry-run] $*"
  # Show the manifest an `apply -f` would send (process substitution or stdin).
  local prev=""
  for a in "$@"; do
    if [[ "$prev" == -f ]]; then
      if [[ "$a" == - ]]; then sed 's/^/    /'; else sed 's/^/    /' "$a"; fi >&2
    fi
    prev="$a"
  done
}
want() { [[ ",$STEPS," == *",$1,"* ]]; }

# --- guards -------------------------------------------------------------------

server=$(oc whoami --show-server 2>/dev/null) || die "not logged in (oc whoami failed)"
[[ "$server" == "$EXPECT_SERVER" ]] || die "connected to $server, expected $EXPECT_SERVER"
oc auth can-i '*' '*' --all-namespaces >/dev/null 2>&1 || die "cluster-admin required"
[[ "$(oc get authentication.config cluster -o jsonpath='{.spec.type}')" == "OIDC" ]] \
  || die "authentication.config type is not OIDC; use scripts/cluster-setup.sh instead"
issuer=$(oc get authentication.config cluster -o jsonpath='{.spec.oidcProviders[0].issuer.issuerURL}')
[[ -n "$issuer" ]] || die "no oidcProviders[0].issuer.issuerURL"
ok "target $server, OIDC issuer $issuer"

audiences() { oc get authentication.config cluster -o json | jq -r '.spec.oidcProviders[0].issuer.audiences[]?'; }

wait_kube_apiserver() {
  # A rollout shows Progressing=True on the kube-apiserver ClusterOperator.
  # Wait for it to start (up to 5 min), then to finish (up to 40 min).
  [[ "$DRY_RUN" == yes ]] && { info "[dry-run] would wait for kube-apiserver rollout"; return; }
  local deadline=$(( $(date +%s) + 300 ))
  until [[ "$(oc get co kube-apiserver -o jsonpath='{.status.conditions[?(@.type=="Progressing")].status}')" == True ]]; do
    (( $(date +%s) < deadline )) || { warn "kube-apiserver never reported Progressing; checking it is settled"; break; }
    sleep "$POLL"
  done
  info "waiting for the kube-apiserver rollout (up to 40 min)"
  oc wait co/kube-apiserver --for=condition=Progressing=False --timeout=40m >/dev/null
  oc wait co/kube-apiserver --for=condition=Available=True --timeout=5m >/dev/null
  oc wait co/kube-apiserver --for=condition=Degraded=False --timeout=5m >/dev/null
  ok "kube-apiserver rollout complete"
}

# --- rollback -------------------------------------------------------------------

if [[ "$ROLLBACK" == yes ]]; then
  warn "ROLLBACK: removing CheCluster/namespace, operator, and the $AUDIENCE audience"
  run oc delete checluster devspaces -n "$DS_NS" --ignore-not-found --wait=true --timeout=10m
  run oc delete namespace "$DS_NS" --ignore-not-found --wait=true --timeout=10m
  for sub in $(oc get subscription -n "$OP_NS" -o json \
      | jq -r '.items[] | select(.spec.name=="devspaces" or .spec.name=="devworkspace-operator") | .metadata.name'); do
    run oc delete subscription "$sub" -n "$OP_NS"
  done
  for csv in $(oc get csv -n "$OP_NS" -o name | grep -E 'devspacesoperator|devworkspace-operator' || true); do
    run oc delete "$csv" -n "$OP_NS"
  done
  [[ "$OP_NS" == openshift-operators ]] || run oc delete namespace "$OP_NS" --ignore-not-found --wait=true --timeout=10m
  # CRDs are left in place deliberately (deleting them deletes every CR of that
  # kind cluster-wide); remove by hand after confirming no other user:
  #   oc get crd -o name | grep -E 'checlusters.org.eclipse.che|devworkspace'
  idx=$(oc get authentication.config cluster -o json \
        | jq --arg a "$AUDIENCE" '.spec.oidcProviders[0].issuer.audiences | index($a)')
  if [[ "$idx" != null ]]; then
    run oc patch authentication.config/cluster --type=json \
      -p "[{\"op\":\"test\",\"path\":\"/spec/oidcProviders/0/issuer/audiences/$idx\",\"value\":\"$AUDIENCE\"},{\"op\":\"remove\",\"path\":\"/spec/oidcProviders/0/issuer/audiences/$idx\"}]"
    wait_kube_apiserver
  fi
  ok "rollback done (CRDs left in place; see comment)"
  exit 0
fi

# --- B2: audience -----------------------------------------------------------------

if want b2; then
  if audiences | grep -qx "$AUDIENCE"; then
    ok "B2: audience $AUDIENCE already present; no rollout needed"
  else
    info "B2: adding audience $AUDIENCE (current: $(audiences | paste -sd, -)); this rolls out kube-apiserver"
    run oc patch authentication.config/cluster --type=json \
      -p "[{\"op\":\"add\",\"path\":\"/spec/oidcProviders/0/issuer/audiences/-\",\"value\":\"$AUDIENCE\"}]"
    wait_kube_apiserver
  fi
fi

# --- B3: operator -----------------------------------------------------------------
# openshift-operators on a shared cluster may hold other Manual subscriptions with
# pending install plans. OLM resolves a namespace's subscriptions together, so a new
# plan there can carry those upgrades. By default we install into a dedicated
# namespace with its own AllNamespaces OperatorGroup, pin the starting CSV, use
# Manual approval, and approve only a plan whose CSVs are all ours.

ours_only() {  # stdin: CSV names, one per line; true if every one is ours
  ! grep -vE '^(devspacesoperator\.v[0-9.]+|devworkspace-operator\.v[0-9.]+)$' | grep -q .
}

if want b3; then
  info "B3: Dev Spaces operator in $OP_NS (startingCSV $STARTING_CSV, Manual approval)"
  if [[ "$OP_NS" == openshift-operators ]]; then
    pending=$(oc get installplan -n "$OP_NS" -o json \
      | jq -r '.items[] | select(.status.phase=="RequiresApproval") | .metadata.name')
    [[ -z "$pending" ]] || die "B3: $OP_NS has install plans awaiting approval ($(paste -sd, <<<"$pending")); a new plan could bundle their upgrades. Use the default --operator-namespace"
  else
    run oc apply -f - <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: $OP_NS
---
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: devspaces-operator
  namespace: $OP_NS
spec: {}
YAML
  fi
  run oc apply -f <(NS="$OP_NS" CSV="$STARTING_CSV" yq '.metadata.namespace = strenv(NS)
      | .spec.installPlanApproval = "Manual" | .spec.startingCSV = strenv(CSV)' \
      "$REPO_ROOT/cluster/devspaces-subscription.yaml")
  if [[ "$DRY_RUN" != yes ]]; then
    deadline=$(( $(date +%s) + 600 ))
    until ip=$(oc get subscription devspaces -n "$OP_NS" -o jsonpath='{.status.installPlanRef.name}' 2>/dev/null) && [[ -n "$ip" ]]; do
      (( $(date +%s) < deadline )) || die "B3: no install plan after 10 min"
      sleep "$POLL"
    done
    csvs=$(oc get installplan "$ip" -n "$OP_NS" -o jsonpath='{range .spec.clusterServiceVersionNames[*]}{@}{"\n"}{end}')
    info "B3: install plan $ip: $(paste -sd, <<<"$csvs")"
    ours_only <<<"$csvs" || die "B3: $ip includes CSVs that are not Dev Spaces/DevWorkspace; NOT approving. Run --rollback"
    [[ "$(oc get installplan "$ip" -n "$OP_NS" -o jsonpath='{.spec.approved}')" == true ]] \
      || oc patch installplan "$ip" -n "$OP_NS" --type=merge -p '{"spec":{"approved":true}}' >/dev/null
    deadline=$(( $(date +%s) + 900 ))
    until [[ "$(oc get csv "$STARTING_CSV" -n "$OP_NS" -o jsonpath='{.status.phase}' 2>/dev/null)" == Succeeded ]]; do
      (( $(date +%s) < deadline )) || die "B3: $STARTING_CSV not Succeeded after 15 min"
      sleep "$POLL"
    done
    ok "B3: $STARTING_CSV Succeeded"
  fi
fi

# --- B4: namespace, secret, CheCluster ------------------------------------------------

if want b4; then
  [[ -r "$CLIENT_SECRET_FILE" ]] || die "B4 needs --client-secret-file (the Keycloak devspaces client secret)"
  info "B4: namespace, $SECRET_NAME, CheCluster (issuer logout URL from $issuer)"
  run oc apply -f <(yq 'select(.kind == "Namespace")' "$REPO_ROOT/cluster/checluster-oidc.yaml")
  if [[ "$DRY_RUN" == yes ]]; then
    info "[dry-run] oc create secret generic $SECRET_NAME -n $DS_NS --from-file=oAuthSecret=<file> | label | apply"
  else
    oc create secret generic "$SECRET_NAME" -n "$DS_NS" \
      --from-file=oAuthSecret=<(tr -d '\r\n' <"$CLIENT_SECRET_FILE") --dry-run=client -o json \
      | jq '.metadata.labels["app.kubernetes.io/part-of"]="che.eclipse.org"' \
      | oc apply -f - >/dev/null
    ok "B4: secret applied (value not printed)"
  fi
  run oc apply -f <(ISSUER="$issuer" yq 'select(.kind == "CheCluster")
      | (.. | select(tag == "!!str")) |= sub("ISSUER_URL"; strenv(ISSUER))' \
      "$REPO_ROOT/cluster/checluster-oidc.yaml")
  if [[ "$DRY_RUN" != yes ]]; then
    deadline=$(( $(date +%s) + 1200 ))
    until [[ "$(oc get checluster devspaces -n "$DS_NS" -o jsonpath='{.status.chePhase}' 2>/dev/null)" == Active ]]; do
      (( $(date +%s) < deadline )) || die "B4: CheCluster not Active after 20 min"
      sleep "$POLL"
    done
    ok "B4: CheCluster Active"
  fi
fi

# --- B5: hand-off -------------------------------------------------------------------

if want b5 && [[ "$DRY_RUN" != yes ]]; then
  url=$(oc get checluster devspaces -n "$DS_NS" -o jsonpath='{.status.cheURL}')
  ok "B5: dashboard $url"
  cat >&2 <<EOF
Next (as the non-admin Keycloak test user, in a private browser window):
  1. Open $url and sign in through Keycloak; the dashboard loads.
  2. Confirm the user namespace was created:  oc get ns -l app.kubernetes.io/component=workspaces-namespace
  3. B6: in Kiro, Dev Spaces > Sign In > $url  (expected to fail at endpoint discovery)
EOF
fi
