#!/usr/bin/env bash
#
# Copy the desktop-side Kiro logs for a test run into an evidence folder, with secrets redacted.
#
# Usage: scripts/collect-kiro-logs.sh -o <outdir> [--session <dir>] [--logs-root <dir>]
#                                     [--host-map <file>]
#
#   -o OUTDIR         output directory (created; must not already contain files)
#   --session DIR     Kiro log session directory (default: newest under the logs root)
#   --logs-root DIR   Kiro logs root (default: ~/.config/Kiro/logs)
#   --host-map FILE   lines "real=generic"; each real string is replaced in the copies.
#                     Keep the map in a gitignored *.local file.
#   -h, --help        show this help
#
# Collected (if present): the Dev Spaces Connector output channel ("Dev Spaces Connector" or the
# older "Red Hat OpenShift Dev Spaces"), Remote - SSH output, each
# window's exthost.log, main.log and sharedprocess.log. Redacted at copy time: JWTs, sha256~
# tokens, Bearer values, OAuth code/state/access_token query and JSON values. The script fails if
# anything token-shaped is left. Writes MANIFEST.txt (source path and sha256 of each original).
#
# Offline tests: bats test/collect-kiro-logs.bats

set -euo pipefail

usage() { awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"; }
die() { echo "error: $*" >&2; exit 1; }

OUTDIR="" SESSION="" LOGS_ROOT="$HOME/.config/Kiro/logs" HOST_MAP=""
while (( $# )); do
  case "$1" in
    -o)          [[ -n "${2:-}" ]] || die "-o needs a value";          OUTDIR="$2";    shift 2 ;;
    --session)   [[ -n "${2:-}" ]] || die "--session needs a value";   SESSION="$2";   shift 2 ;;
    --logs-root) [[ -n "${2:-}" ]] || die "--logs-root needs a value"; LOGS_ROOT="$2"; shift 2 ;;
    --host-map)  [[ -n "${2:-}" ]] || die "--host-map needs a value";  HOST_MAP="$2";  shift 2 ;;
    -h|--help)   usage; exit 0 ;;
    *)           die "unknown argument: $1 (see --help)" ;;
  esac
done
[[ -n "$OUTDIR" ]] || die "-o is required"
if [[ -z "$SESSION" ]]; then
  SESSION=$(find "$LOGS_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort | tail -1)
  [[ -n "$SESSION" ]] || die "no log sessions under $LOGS_ROOT"
  SESSION="$LOGS_ROOT/$SESSION"
fi
[[ -d "$SESSION" ]] || die "session directory not found: $SESSION"
[[ -z "$HOST_MAP" || -r "$HOST_MAP" ]] || die "host map not readable: $HOST_MAP"
if [[ -d "$OUTDIR" ]] && [[ -n "$(ls -A "$OUTDIR")" ]]; then die "$OUTDIR is not empty"; fi
mkdir -p "$OUTDIR"

# sed script: token redaction first, then the host map.
SED_SCRIPT=$(mktemp); trap 'rm -f "$SED_SCRIPT"' EXIT
cat >"$SED_SCRIPT" <<'EOF'
s/eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*/<redacted-jwt>/g
s/sha256~[A-Za-z0-9_-]+/<redacted-sha256-token>/g
s/([Bb]earer )[^ "'\'',]+/\1<redacted>/g
s/([?&](code|state|access_token|refresh_token|id_token)=)[^&" ]+/\1<redacted>/g
s/("(accessToken|access_token|refresh_token|id_token|token)" *: *")[^"]+/\1<redacted>/g
EOF
if [[ -n "$HOST_MAP" ]]; then
  while IFS='=' read -r real generic; do
    [[ -z "$real" || "$real" == \#* ]] && continue
    printf 's/%s/%s/g\n' "$(sed 's/[][\/.^$*+?(){}|]/\\&/g' <<<"$real")" "${generic//\//\\/}" >>"$SED_SCRIPT"
  done <"$HOST_MAP"
fi

: >"$OUTDIR/MANIFEST.txt"
count=0
while IFS= read -r -d '' src; do
  rel=${src#"$SESSION"/}
  dest="$OUTDIR/$(tr '/ ' '__' <<<"$rel")"
  sed -E -f "$SED_SCRIPT" "$src" >"$dest"
  printf '%s  %s\n' "$(sha256sum "$src" | cut -d' ' -f1)" "$rel" >>"$OUTDIR/MANIFEST.txt"
  count=$((count + 1))
done < <(find "$SESSION" -type f \( -name '*Red Hat OpenShift Dev Spaces.log' -o -name '*Dev Spaces Connector.log' -o -name '*Remote - SSH.log' \
           -o -name exthost.log -o -name main.log -o -name sharedprocess.log \) -print0 | sort -z)
(( count > 0 )) || die "no matching logs in $SESSION"

if grep -rEl 'eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.|sha256~[A-Za-z0-9_-]{10,}' "$OUTDIR" >/dev/null; then
  die "token-shaped strings left in $OUTDIR; do not commit it"
fi
echo "collected $count log(s) from $SESSION into $OUTDIR"
