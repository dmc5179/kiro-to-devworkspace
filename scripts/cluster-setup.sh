#!/usr/bin/env bash
#
# One-command cluster setup for the Phase 3 Connector tests (task C3 in
# docs/phase3-test-plan.md). Run as cluster-admin against a fresh OpenShift
# 4.2x cluster. Idempotent: every mutation is an apply or a guarded patch.
#
# Steps:
#   1. Verify cluster-admin (oc auth can-i '*' '*' --all-namespaces).
#   2. Apply cluster/devspaces-subscription.yaml; bounded-poll (15 min) for
#      the devspacesoperator CSV to reach phase Succeeded; warn if not 3.31.x.
#   3. Apply cluster/checluster.yaml; bounded-poll (20 min) for chePhase
#      Active; print .status.cheURL.
#   4. Add an htpasswd identity provider named devspaces-htpasswd WITHOUT
#      clobbering existing IdPs, granting the user no cluster role.
#   5. Write the credentials to .test-user.local (gitignored, mode 600).
#   6. Print next steps and an audit note: the APIServer audit profile is
#      deliberately NOT changed -- OpenShift's Default profile already logs
#      request URIs (Metadata level), and pods/exec URIs carry the exec
#      command arguments, which is enough for the C14 audit check.

# shellcheck disable=SC1091  # lib.sh lives next to this script, as in the other scripts/
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLUSTER_DIR="$REPO_ROOT/cluster"

readonly CSV_WAIT_TIMEOUT=900     # 15 minutes for the CSV to install
readonly CHE_WAIT_TIMEOUT=1200    # 20 minutes for Dev Spaces to go Active
readonly POLL_INTERVAL=15         # seconds between status polls
readonly IDP_NAME="devspaces-htpasswd"
readonly HTPASSWD_SECRET="htpass-secret"
readonly DEVSPACES_NS="openshift-devspaces"
readonly OAUTH_NS="openshift-config"

DRY_RUN=no
SKIP_OPERATOR=no
SKIP_IDP=no
TEST_USER="devspaces-user1"

usage() {
  cat <<'EOF' >&2
One-command cluster setup for the Phase 3 Connector tests (docs/phase3-test-plan.md, C3).

Usage: scripts/cluster-setup.sh [flags]

  --user NAME      Non-admin test user to create (default: devspaces-user1)
  --skip-operator  Assume the Dev Spaces operator is already installed;
                   only (re)apply the CheCluster
  --skip-idp       Leave the OAuth identity provider and .test-user.local alone
  --dry-run        Print every oc command instead of running it
  -h, --help       This help

Run as cluster-admin. Idempotent: re-running converges (the htpasswd secret is
re-applied from the stored password, and existing identity providers are never
removed or replaced).
EOF
}

while (( $# )); do
  case "$1" in
    --user)          TEST_USER="${2:?--user needs a value}"; shift 2 ;;
    --skip-operator) SKIP_OPERATOR=yes; shift ;;
    --skip-idp)      SKIP_IDP=yes; shift ;;
    --dry-run)       DRY_RUN=yes; shift ;;
    -h|--help)       usage; exit 0 ;;
    *)               usage; die "unknown argument: $1" ;;
  esac
done

# Colon would corrupt the htpasswd file; whitespace/newlines would corrupt
# .test-user.local. Keep the test user to a plain name.
[[ "$TEST_USER" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] \
  || die "--user must be a plain name (letters, digits, . _ -); got '$TEST_USER'"

require_tools oc jq htpasswd openssl

if [[ "$DRY_RUN" == yes ]]; then
  # Shadow the binary so every oc invocation is echoed, not run. Code that
  # needs OUTPUT from oc branches on DRY_RUN and prints the command instead.
  oc() { info "[dry-run] oc" "$@"; }
fi

# --- wait helpers -----------------------------------------------------------
#
# Bounded polls rather than `oc wait`: the CSV name is not known up front (it
# carries the version, e.g. devspacesoperator.v3.31.5) and CheCluster status
# transitions are easier to report per poll.

# Poll until the devspacesoperator CSV in openshift-operators reports
# Succeeded; print its name (without the csv/ prefix) on success.
wait_for_csv() {
  local deadline=$(( $(date +%s) + CSV_WAIT_TIMEOUT ))
  local name phase
  while :; do
    name=$(oc get csv -n openshift-operators -o name 2>/dev/null \
             | grep devspacesoperator | head -n1 || true)
    if [[ -n "$name" ]]; then
      phase=$(oc get "$name" -n openshift-operators \
                -o jsonpath='{.status.phase}' 2>/dev/null || true)
      case "$phase" in
        Succeeded)
          ok "CSV $name is Succeeded"
          printf '%s\n' "${name#csv/}"
          return 0
          ;;
        Failed)
          die "$name reports phase Failed. Inspect with: oc get $name -n openshift-operators -o yaml"
          ;;
        *)
          info "  CSV $name phase: ${phase:-unknown}; retrying in ${POLL_INTERVAL}s (budget $((CSV_WAIT_TIMEOUT / 60))m)"
          ;;
      esac
    else
      info "  no devspacesoperator CSV in openshift-operators yet; retrying in ${POLL_INTERVAL}s (budget $((CSV_WAIT_TIMEOUT / 60))m)"
    fi
    (( $(date +%s) < deadline )) \
      || die "timed out after $((CSV_WAIT_TIMEOUT / 60))m waiting for the devspacesoperator CSV to reach Succeeded"
    sleep "$POLL_INTERVAL"
  done
}

# Poll until the CheCluster reports chePhase Active.
wait_for_checluster() {
  local deadline=$(( $(date +%s) + CHE_WAIT_TIMEOUT ))
  local phase
  while :; do
    phase=$(oc get checluster devspaces -n "$DEVSPACES_NS" \
              -o jsonpath='{.status.chePhase}' 2>/dev/null || true)
    case "$phase" in
      Active)
        ok "CheCluster devspaces/$DEVSPACES_NS is Active"
        return 0
        ;;
      Failed)
        die "CheCluster reports chePhase Failed. Inspect with: oc get checluster devspaces -n $DEVSPACES_NS -o yaml"
        ;;
      *)
        info "  chePhase: ${phase:-<no status yet>}; retrying in ${POLL_INTERVAL}s (budget $((CHE_WAIT_TIMEOUT / 60))m)"
        ;;
    esac
    (( $(date +%s) < deadline )) \
      || die "timed out after $((CHE_WAIT_TIMEOUT / 60))m waiting for chePhase=Active"
    sleep "$POLL_INTERVAL"
  done
}

# --- htpasswd identity provider ---------------------------------------------
#
# Non-clobber contract:
#   * The secret is re-applied (idempotent) from the password chosen below, so
#     the cluster always converges to what .test-user.local holds.
#   * oauth/cluster is only patched when no identityProvider named
#     devspaces-htpasswd exists yet (checked by reading spec.identityProviders
#     first), and the JSON patch APPENDS to /spec/identityProviders -- any
#     other IdPs (kubeadmin, LDAP, ...) are left untouched.
#   * The user is granted NO cluster role: no ClusterRoleBinding, no
#     `oc adm policy add-cluster-role-to-user`. Only default authenticated
#     access; Dev Spaces provisions the user namespace on first dashboard login.
setup_htpasswd_idp() {
  local user="$1"
  local cred_file="$REPO_ROOT/.test-user.local"
  local password="" stored_user existing idp_json patch_json path tmpfile

  if [[ "$DRY_RUN" == yes ]]; then
    info "[dry-run] oc get oauth cluster -o json   # list existing identityProviders"
    info "[dry-run] htpasswd -B -b <tmpfile> $user <password: stored in .test-user.local or freshly generated>"
    info "[dry-run] oc create secret generic $HTPASSWD_SECRET --from-file=htpasswd=<tmpfile> -n $OAUTH_NS --dry-run=client -o yaml | oc apply -f -"
    info "[dry-run] oc patch oauth cluster --type=json   # append the $IDP_NAME identityProvider (only if absent)"
    info "[dry-run] would write $cred_file (username/password, mode 600, gitignored)"
    return 0
  fi

  # Read the existing IdPs FIRST; never clobber.
  existing=$(oc get oauth cluster -o json 2>/dev/null \
    | jq -r '(.spec.identityProviders // []) | map(.name) | join("\n")' 2>/dev/null) || existing=""

  # Password: reuse the one stored for this --user so re-runs do not rotate
  # it; otherwise generate. The password is never printed to stdout.
  if [[ -f "$cred_file" ]]; then
    stored_user=$(grep '^username=' "$cred_file" | head -n1 | cut -d= -f2- || true)
    [[ "$stored_user" == "$user" ]] \
      && password=$(grep '^password=' "$cred_file" | head -n1 | cut -d= -f2- || true)
  fi
  if [[ -n "$password" ]]; then
    info "Reusing the password stored in $cred_file"
  else
    password="$(openssl rand -base64 18)"
    info "Generated a new password for $user (not printed; it is written to $cred_file)"
  fi

  # Rebuild the secret from the chosen password on every run. The temp file
  # (mode 600 from mktemp) holds only the bcrypt hash and is removed below.
  tmpfile=$(mktemp "${TMPDIR:-/tmp}/htpasswd.XXXXXX")
  _HTPASSWD_TMP="$tmpfile"
  trap 'rm -f "$_HTPASSWD_TMP"' EXIT
  htpasswd -B -b "$tmpfile" "$user" "$password" \
    || die "htpasswd failed to write the bcrypt entry"
  oc create secret generic "$HTPASSWD_SECRET" \
       --from-file="htpasswd=$tmpfile" -n "$OAUTH_NS" \
       --dry-run=client -o yaml | oc apply -f - \
    || die "failed to apply secret $HTPASSWD_SECRET in $OAUTH_NS"
  rm -f "$tmpfile"
  _HTPASSWD_TMP=""
  ok "Secret $HTPASSWD_SECRET applied in $OAUTH_NS"

  if grep -qx "$IDP_NAME" <<<"$existing"; then
    ok "identityProvider $IDP_NAME already present on oauth/cluster; not modified"
  else
    idp_json=$(jq -n --arg name "$IDP_NAME" --arg secret "$HTPASSWD_SECRET" \
      '{name: $name, mappingMethod: "claim", type: "HTPasswd",
        htpasswd: {fileData: {name: $secret}}}')
    # A cluster with no IdPs at all lacks the array itself, in which case the
    # patch must create it rather than append.
    if oc get oauth cluster -o json 2>/dev/null \
         | jq -e '.spec | has("identityProviders")' >/dev/null 2>&1; then
      path="/spec/identityProviders/-"
    else
      # Creating the array: the value must itself be an array.
      path="/spec/identityProviders"
      idp_json=$(jq -c '[.]' <<<"$idp_json")
    fi
    patch_json=$(jq -n --arg path "$path" --argjson value "$idp_json" \
      '[{op: "add", path: $path, value: $value}]')
    info "Patching oauth/cluster: adding identityProvider $IDP_NAME at $path (existing IdPs untouched)"
    oc patch oauth cluster --type=json -p "$patch_json" \
      || die "failed to patch oauth/cluster"
    ok "identityProvider $IDP_NAME added to oauth/cluster"
  fi

  # NO cluster role for the user -- see the contract above.
  info "No cluster role granted to $user (authenticated-level access only)"

  # Credentials file: gitignored via the *.local rule in .gitignore.
  ( umask 077
    printf 'username=%s\n' "$user" >"$cred_file"
    printf 'password=%s\n' "$password" >>"$cred_file" )
  chmod 600 "$cred_file"
  ok "Credentials written to $cred_file (mode 600)"
}

# --- 1. cluster-admin gate ---------------------------------------------------

if [[ "$DRY_RUN" == yes ]]; then
  info "[dry-run] oc auth can-i '*' '*' --all-namespaces"
else
  info "Checking for cluster-admin permissions"
  [[ "$(oc auth can-i '*' '*' --all-namespaces 2>/dev/null || true)" == "yes" ]] \
    || die "not running as cluster-admin. Log in as kubeadmin (or equivalent) first."
fi

# --- 2. operator --------------------------------------------------------------

if [[ "$SKIP_OPERATOR" == yes ]]; then
  info "Skipping the operator install (--skip-operator); assuming Dev Spaces is already installed"
else
  [[ -f "$CLUSTER_DIR/devspaces-subscription.yaml" ]] \
    || die "missing $CLUSTER_DIR/devspaces-subscription.yaml"
  info "Applying the Dev Spaces Subscription (channel stable, redhat-operators)"
  oc apply -f "$CLUSTER_DIR/devspaces-subscription.yaml"
  if [[ "$DRY_RUN" == yes ]]; then
    info "[dry-run] would wait up to $((CSV_WAIT_TIMEOUT / 60))m for the devspacesoperator CSV to reach phase Succeeded in openshift-operators"
  else
    csv_name=$(wait_for_csv)
    csv_version=$(oc get "csv/$csv_name" -n openshift-operators \
                    -o jsonpath='{.spec.version}' 2>/dev/null || true)
    [[ -n "$csv_version" ]] || csv_version="${csv_name#devspacesoperator.v}"
    ok "Dev Spaces operator installed: $csv_name (version $csv_version)"
    case "$csv_version" in
      3.31.*) : ;;
      *) warn "CSV version $csv_version is not 3.31.x; the Phase 3 plan targets Dev Spaces 3.31.x" ;;
    esac
  fi
fi

# --- 3. CheCluster -------------------------------------------------------------

[[ -f "$CLUSTER_DIR/checluster.yaml" ]] || die "missing $CLUSTER_DIR/checluster.yaml"
info "Applying the CheCluster (namespace $DEVSPACES_NS)"
oc apply -f "$CLUSTER_DIR/checluster.yaml"
if [[ "$DRY_RUN" == yes ]]; then
  info "[dry-run] would wait up to $((CHE_WAIT_TIMEOUT / 60))m for checluster/devspaces chePhase Active in $DEVSPACES_NS"
  info "[dry-run] oc get checluster devspaces -n $DEVSPACES_NS -o jsonpath='{.status.cheURL}'"
  che_url=""
else
  wait_for_checluster
  che_url=$(oc get checluster devspaces -n "$DEVSPACES_NS" \
              -o jsonpath='{.status.cheURL}' 2>/dev/null || true)
  if [[ -n "$che_url" ]]; then
    ok "Dev Spaces dashboard: $che_url"
  else
    warn ".status.cheURL is empty; check: oc get checluster devspaces -n $DEVSPACES_NS -o yaml"
  fi
fi

# --- 4/5. identity provider + credentials file ---------------------------------

if [[ "$SKIP_IDP" == yes ]]; then
  info "Skipping the htpasswd identity provider and .test-user.local (--skip-idp)"
else
  setup_htpasswd_idp "$TEST_USER"
fi

# --- 6. next steps + audit note -------------------------------------------------

if [[ "$DRY_RUN" == yes ]]; then
  dashboard="[dry-run] oc get checluster devspaces -n $DEVSPACES_NS -o jsonpath='{.status.cheURL}'"
  api_url="[dry-run] oc whoami --show-server"
else
  dashboard="${che_url:-<unknown>}"
  api_url="$(oc whoami --show-server 2>/dev/null || true)"
fi

echo
echo "Cluster setup done. Next steps:"
echo "  1. Dev Spaces dashboard: $dashboard"
echo "  2. API server:           $api_url"
echo "  3. Log in to the dashboard ONCE as $TEST_USER (password in"
echo "     .test-user.local). That first login is what makes Dev Spaces"
echo "     provision the user namespace the Connector will target."
echo
echo "Audit note: the APIServer audit profile was NOT changed. OpenShift's"
echo "  Default profile already logs request URIs (Metadata level), and pods/exec"
echo "  URIs carry the exec command arguments -- sufficient for the C14 audit"
echo "  check, with no profile change and no per-cluster divergence."
