#!/usr/bin/env bash
#
# Collect evidence about a running Kiro-on-Dev-Spaces workspace pod.
#
# Usage: scripts/collect-evidence.sh -n <namespace> -w <devworkspace-name> \
#                                    [-o <outdir>] [--label <text>]
#
#   -n NAMESPACE   namespace holding the DevWorkspace (required)
#   -w NAME        DevWorkspace name (required)
#   -o OUTDIR      output directory
#                  (default: docs/evidence/<UTC yyyymmddTHHMMSSZ>-<workspace>[-<label>])
#   --label TEXT   short tag appended to the default output directory name
#   -h, --help     show this help
#
# One file per item is written to the output directory, plus summary.md with a
# PASS/INFO/WARN table and the exact commands run. Secrets are redacted at
# write time: env values whose NAME matches TOKEN|SECRET|PASSWORD|KEY become
# "<redacted>" in devworkspace.yaml and pod.yaml; ps output has every
# token-bearing argument redacted. The Kiro auth token file is only stat'ed --
# its contents are never read, copied or hashed.
#
# Offline tests: bats test/collect-evidence.bats

# shellcheck disable=SC1091  # lib.sh lives next to this script, as in the other scripts/
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Print the comment block under the shebang, minus the leading "# ".
usage() {
  awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"
}

# --- arguments ---------------------------------------------------------------

NS="" WS="" OUTDIR="" LABEL=""
while (( $# )); do
  case "$1" in
    -n)      [[ -n "${2:-}" ]] || die "-n needs a value";      NS="$2";    shift 2 ;;
    -w)      [[ -n "${2:-}" ]] || die "-w needs a value";      WS="$2";    shift 2 ;;
    -o)      [[ -n "${2:-}" ]] || die "-o needs a value";      OUTDIR="$2"; shift 2 ;;
    --label) [[ -n "${2:-}" ]] || die "--label needs a value"; LABEL="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *)       usage >&2; die "unknown argument: $1" ;;
  esac
done
[[ -n "$NS" && -n "$WS" ]] || { usage >&2; die "-n <namespace> and -w <devworkspace-name> are required"; }

# --- preconditions -----------------------------------------------------------

require_tools oc jq yq timeout
require_login

ts=$(date -u +%Y%m%dT%H%M%SZ)
LABEL="${LABEL//[^A-Za-z0-9._-]/-}"   # keep the directory name filesystem-safe
OUTDIR="${OUTDIR:-docs/evidence/${ts}-${WS}${LABEL:+-${LABEL}}}"
mkdir -p "$OUTDIR"
info "collecting evidence for '$WS' in namespace '$NS'"
info "outdir: $OUTDIR"

CMDFILE="$OUTDIR/.commands.log"
ROWS="$OUTDIR/.summary.tsv"
: > "$CMDFILE"
: > "$ROWS"

record() { printf '%s\n' "$*" >> "$CMDFILE"; }

add_row() { # <item> <value> <status>   (one summary.md table row)
  local v="${2:-}"
  v="${v//$'\n'/; }"; v="${v//$'\t'/ }"; v="${v//|/\\|}"
  [[ -n "$v" ]] || v="-"
  printf '%s\t%s\t%s\n' "$1" "$v" "$3" >> "$ROWS"
}

passif() { # passif <expected> <actual> -> prints PASS or WARN
  [[ "$2" == "$1" ]] && echo PASS || echo WARN
}

# --- redaction ---------------------------------------------------------------
#
# Replace the *value* of any env-like map ({name, value}) whose name matches
# TOKEN|SECRET|PASSWORD|KEY, anywhere in the resource. This single recursive
# rule covers DevWorkspace spec.template.components[].container.env[] and Pod
# spec.containers[].env[] alike. Only values are touched; variable names stay
# so the evidence stays useful.
# shellcheck disable=SC2016  # the expression is quoted yq, not shell
readonly REDACT_EXPR='(.. | select(type == "!!map" and has("name") and has("value") and (.name | test("TOKEN|SECRET|PASSWORD|KEY"))) | .value) = "<redacted>"'

add_row "devworkspace.name" "$WS" "INFO"
add_row "outdir" "$OUTDIR" "INFO"

# --- 1. DevWorkspace ---------------------------------------------------------

record "oc get devworkspace $WS -n $NS -o json"
if ! dw_json=$(oc get devworkspace "$WS" -n "$NS" -o json 2>&1); then
  die "DevWorkspace '$WS' not found in namespace '$NS' (or not readable): $(tail -n1 <<<"$dw_json")"
fi

dw_id=$(jq -r '.status.devworkspaceId // ""' <<<"$dw_json")
[[ -n "$dw_id" ]] || die "DevWorkspace '$WS' has no status.devworkspaceId yet (is the DevWorkspace controller running?)."
dw_phase=$(jq -r '.status.phase // "unknown"' <<<"$dw_json")

# Kept as YAML: yq echoes JSON for JSON input unless pretty-print (-P) is set.
printf '%s' "$dw_json" | yq -P "$REDACT_EXPR" > "$OUTDIR/devworkspace.yaml"
add_row "devworkspace.id" "$dw_id" "INFO"
add_row "devworkspace.phase" "$dw_phase" "$(passif Running "$dw_phase")"

# --- 2. Pod ------------------------------------------------------------------

record "oc get pod -n $NS -l controller.devfile.io/devworkspace_id=$dw_id -o json"
if ! pod_list=$(oc get pod -n "$NS" -l "controller.devfile.io/devworkspace_id=$dw_id" -o json 2>&1); then
  die "could not list pods for devworkspaceId $dw_id: $(tail -n1 <<<"$pod_list")"
fi
pod_json=$(jq -c '.items[0] // empty' <<<"$pod_list")
[[ -n "$pod_json" ]] || die "no pod with label controller.devfile.io/devworkspace_id=$dw_id in namespace $NS."

pod_name=$(jq -r '.metadata.name // ""' <<<"$pod_json")
pod_phase=$(jq -r '.status.phase // "unknown"' <<<"$pod_json")
scc=$(jq -r '.metadata.annotations["openshift.io/scc"] // "unset"' <<<"$pod_json")

printf '%s' "$pod_json" | yq -P "$REDACT_EXPR" > "$OUTDIR/pod.yaml"

add_row "pod.name" "$pod_name" "INFO"
add_row "pod.node" "$(jq -r '.spec.nodeName // "unknown"' <<<"$pod_json")" "INFO"
add_row "pod.phase" "$pod_phase" "$(passif Running "$pod_phase")"
add_row "pod.scc (expect restricted-v2)" "$scc" "$(passif restricted-v2 "$scc")"

# Per-container security context and resources, straight from the pod spec.
while IFS=$'\t' read -r cname ruser rnonroot ape req lim; do
  [[ -n "$cname" ]] || continue
  add_row "pod.container.$cname.runAsUser" "$ruser" "INFO"
  add_row "pod.container.$cname.runAsNonRoot" "$rnonroot" "$(passif true "$rnonroot")"
  add_row "pod.container.$cname.allowPrivilegeEscalation" "$ape" "$(passif false "$ape")"
  add_row "pod.container.$cname.resources.requests" "$req" "INFO"
  add_row "pod.container.$cname.resources.limits" "$lim" "INFO"
done < <(jq -r '
  .spec.containers[] | [
    .name,
    (.securityContext?.runAsUser?                | if . == null then "unset" else tostring end),
    (.securityContext?.runAsNonRoot?             | if . == null then "unset" else tostring end),
    (.securityContext?.allowPrivilegeEscalation? | if . == null then "unset" else tostring end),
    (((.resources.requests // {}) | to_entries | map("\(.key)=\(.value)") | join(",")) | if . == "" then "unset" else . end),
    (((.resources.limits // {})   | to_entries | map("\(.key)=\(.value)") | join(",")) | if . == "" then "unset" else . end)
  ] | @tsv' <<<"$pod_json")

# --- 3. Events ---------------------------------------------------------------

record "oc get events -n $NS --field-selector involvedObject.name=$pod_name --sort-by=.lastTimestamp"
if oc get events -n "$NS" --field-selector "involvedObject.name=$pod_name" --sort-by=.lastTimestamp \
     > "$OUTDIR/events.txt" 2>&1; then
  add_row "events (pod-scoped)" "$(awk 'END{print NR}' "$OUTDIR/events.txt") lines" "INFO"
else
  add_row "events (pod-scoped)" "collection failed; see events.txt" "WARN"
fi

# --- 4. Main container and execs ---------------------------------------------

MAIN_CONT="" MAIN_HOW=""

# The Kiro Connector installs its remote extension host into the workspace's
# main container: the container backed by the DevWorkspace component with
# mountSources: true. If the DevWorkspace cannot tell us (or the name does not
# exist in the pod), fall back to the first container not named che-gateway or
# *-page (the editor page containers only serve the landing page).
pick_main_container() {
  local cand
  cand=$(jq -r '[.spec.template.components[]?
                  | select(.container != null and .container.mountSources == true)
                  | .name][0] // empty' <<<"$dw_json" 2>/dev/null || true)
  if [[ -n "$cand" ]] \
     && jq -e --arg c "$cand" 'any(.spec.containers[]?; .name == $c)' \
          <<<"$pod_json" >/dev/null 2>&1; then
    MAIN_CONT="$cand"
    MAIN_HOW="component with mountSources: true"
    return 0
  fi
  cand=$(jq -r '[.spec.containers[].name
                  | select(. != "che-gateway" and (. | test("-page$") | not))][0]
                // empty' <<<"$pod_json" 2>/dev/null || true)
  if [[ -n "$cand" ]]; then
    MAIN_CONT="$cand"
    MAIN_HOW="fallback: first container not che-gateway/*-page"
    return 0
  fi
  return 1
}

if pick_main_container; then
  add_row "main container" "$MAIN_CONT ($MAIN_HOW)" "INFO"
else
  die "could not identify the main container in pod $pod_name."
fi

# run_exec <outfile> <summary-item> <remote sh snippet>
# Every exec is wrapped in `timeout 60` so a hung container cannot hang the
# whole collection. A single failing exec is recorded as WARN and the run
# continues -- evidence collection is best-effort by design.
run_exec() {
  local out="$1" item="$2" snippet="$3"
  record "timeout 60 oc exec $pod_name -n $NS -c $MAIN_CONT -- sh -c $(printf '%q' "$snippet")"
  if timeout 60 oc exec "$pod_name" -n "$NS" -c "$MAIN_CONT" -- sh -c "$snippet" \
       > "$OUTDIR/$out" 2> "$OUTDIR/$out.err"; then
    rm -f "$OUTDIR/$out.err"
    add_row "$item" "collected" "PASS"
  else
    add_row "$item" "exec failed (see $out.err)" "WARN"
    warn "$item: exec failed; keeping going"
  fi
}

# The snippets below are single-quoted on purpose: $HOME must be expanded by
# the remote shell inside the pod, not by this script.
run_exec id.txt "exec: id.txt" 'id; hostname'

run_exec ps.txt "exec: ps.txt" 'ps -eo pid,user,rss,args --sort=-rss | head -40'
# Redact every whitespace-delimited word containing "token": the REH argv
# carries --connection-token=<uuid>, which must never reach the evidence.
sed -E -i 's/[^[:space:]]*[Tt]oken[^[:space:]]*/<redacted>/g' "$OUTDIR/ps.txt"

# shellcheck disable=SC2016  # expanded by the remote shell, see above
run_exec kiro-server.txt "exec: kiro-server.txt" \
  'for d in "$HOME/.kiro-server" "$HOME/.kiro-ssh"; do [ -d "$d" ] && { echo "== $d"; ls -la "$d"; ls -la "$d/bin" 2>/dev/null; du -sh "$d"; }; done; true'

# shellcheck disable=SC2016  # expanded by the remote shell, see above
run_exec home.txt "exec: home.txt" \
  'stat -c "%A %a %U:%G %n" "$HOME" "$HOME/.aws" "$HOME/.aws/sso" "$HOME/.aws/sso/cache" 2>/dev/null; df -h "$HOME" 2>/dev/null; findmnt -T "$HOME" 2>/dev/null || { mount 2>/dev/null | grep "$HOME"; true; }'

# SECURITY: token-presence.txt holds file *metadata* only. The Kiro auth token
# file is never cat'ed, copied, hashed or otherwise read here -- `stat` is the
# only thing that ever touches it. If any part of this pipeline ever changes,
# the "never read the token contents" invariant still holds.
# shellcheck disable=SC2016  # expanded by the remote shell, see above
run_exec token-presence.txt "exec: token-presence.txt" \
  'if [ -f "$HOME/.aws/sso/cache/kiro-auth-token.json" ]; then stat -c "%n mode=%a owner=%U:%G size=%s bytes mtime=%y" "$HOME/.aws/sso/cache/kiro-auth-token.json"; else echo "kiro-auth-token.json: absent"; fi'

# shellcheck disable=SC2016  # expanded by the remote shell, see above
run_exec limits.txt "exec: limits.txt" \
  'cat /sys/fs/cgroup/cpu.max /sys/fs/cgroup/memory.max 2>/dev/null'

# --- 5. Derived findings -----------------------------------------------------

if [[ -s "$OUTDIR/kiro-server.txt" ]] && ! grep -qi "no such file" "$OUTDIR/kiro-server.txt" 2>/dev/null; then
  add_row "Kiro REH (~/.kiro-server or ~/.kiro-ssh)" "installed" "PASS"
else
  add_row "Kiro REH (~/.kiro-server or ~/.kiro-ssh)" "not found (Connector REH not installed yet?)" "WARN"
fi

if grep -q "absent" "$OUTDIR/token-presence.txt" 2>/dev/null; then
  add_row "kiro auth token file" "absent" "INFO"
else
  add_row "kiro auth token file" "present; metadata only, contents never read" "INFO"
fi

add_row "redaction" \
  "env values matching TOKEN|SECRET|PASSWORD|KEY -> <redacted> (devworkspace.yaml, pod.yaml); ps args containing token -> <redacted>" \
  "INFO"

# --- summary.md --------------------------------------------------------------

{
  echo "# Workspace evidence: $WS"
  echo
  echo "Generated (UTC): $ts"
  echo "Namespace: \`$NS\`"
  [[ -n "$LABEL" ]] && echo "Label: $LABEL"
  echo
  echo "| item | value | status |"
  echo "|---|---|---|"
  while IFS=$'\t' read -r item value status; do
    printf '| %s | %s | %s |\n' "$item" "$value" "$status"
  done < "$ROWS"
  echo
  echo "## Exact commands run"
  echo
  echo '```text'
  cat "$CMDFILE"
  echo '```'
} > "$OUTDIR/summary.md"

ok "evidence collected in $OUTDIR"
