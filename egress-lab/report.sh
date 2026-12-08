#!/bin/bash
# Parses the squid access log (egress-lab/logs/access.log) into a markdown table:
#   Host | Port | Requests | First seen (UTC) | Last seen (UTC)
# Writes egress-lab/logs/report.md and prints it. This table is the raw material
# for the Kiro egress allowlist (task C5).
set -euo pipefail

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG="$LAB_DIR/logs/access.log"
OUT="$LAB_DIR/logs/report.md"

# The squid access log is written by the container's squid user, which maps to a
# host subuid that does not own the file (mode 0640), so the host copy is often
# not readable by the invoking user. Prefer the host file when readable, else
# read it out of the running proxy container (report runs while the lab is up).
TMP_LOG="$(mktemp /tmp/kiro-egress-access.XXXXXX.log)"
trap 'rm -f "$TMP_LOG"' EXIT
if [ -s "$LOG" ] && [ -r "$LOG" ]; then
  cat "$LOG" > "$TMP_LOG"
elif command -v podman >/dev/null 2>&1 \
  && podman ps --format '{{.Names}}' 2>/dev/null | grep -qx kiro-egress-proxy; then
  podman exec kiro-egress-proxy cat /var/log/squid/access.log > "$TMP_LOG" 2>/dev/null || true
fi

if [ ! -s "$TMP_LOG" ]; then
  echo "egress-lab: no egress recorded yet ($LOG is empty or missing)." >&2
  echo "Connect Kiro first, use it, then run this script." >&2
  exit 1
fi

# Pass 1: pull host+port out of the squid kiro_egress format
#   <epoch> <client-ip> <method> "<url>" <status> <bytes>
# CONNECT -> url is "host:port"; plain HTTP -> "http://host[:port]/path".
awk -F'"' '
  NF >= 2 {
    split($1, meta, " ")
    ts = meta[1]
    url = $2
    if (ts !~ /^[0-9]+$/ || url == "" || url == "-") next

    scheme = ""
    if (url ~ /^https:\/\//)      { scheme = "https"; sub(/^https:\/\//, "", url) }
    else if (url ~ /^http:\/\//)  { scheme = "http";  sub(/^http:\/\//,  "", url) }

    hp = url
    slash = index(hp, "/")
    if (slash > 1) hp = substr(hp, 1, slash - 1)
    at = index(hp, "@")                 # drop userinfo if present
    if (at > 1) hp = substr(hp, at + 1)
    if (hp == "") next

    # trailing numeric port?
    host = hp; port = ""
    if (hp ~ /:[0-9]+$/) {
      colon = match(hp, /:[0-9]+$/)
      host = substr(hp, 1, colon - 1)
      port = substr(hp, colon + 1)
    }
    if (port == "") {
      if (scheme == "https") port = 443
      else if (scheme == "http") port = 80
      else next                      # unknown form, skip
    }

    key = host SUBSEP port
    if (!(key in cnt)) first[key] = ts
    cnt[key]++
    last[key] = ts
  }
  END {
    for (k in cnt) {
      split(k, kv, SUBSEP)
      printf "%s\t%s\t%d\t%s\t%s\n", kv[1], kv[2], cnt[k], first[k], last[k]
    }
  }
' "$TMP_LOG" | sort -t "$(printf '\t')" -k3,3nr -k1,1 > "$LAB_DIR/logs/report.tsv"

[ -s "$LAB_DIR/logs/report.tsv" ] || { echo "egress-lab: log had no parsable request lines." >&2; exit 1; }

# Pass 2: markdown, timestamps in UTC.
{
  echo "# Kiro egress report"
  echo
  echo "- Generated: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
  echo "- Source: \`egress-lab/logs/access.log\` (squid logformat \`kiro_egress\`, see \`egress-lab/squid.conf.tmpl\`)"
  echo "- Meaning: CONNECT rows are HTTPS tunnels (host:443) - the Kiro remote extension host and agent; http/https rows are plain-HTTP proxy requests. DNS resolution does not go through the proxy and is not listed."
  echo "- This is the source list for the egress allowlist (task C5)."
  echo
  echo "| Host | Port | Requests | First seen (UTC) | Last seen (UTC) |"
  echo "|---|---:|---:|---|---|"
  awk -F'\t' '
    {
      printf "| %s | %s | %s | %s | %s |\n", $1, $2, $3,
        strftime("%Y-%m-%d %H:%M:%S", $4, 1), strftime("%Y-%m-%d %H:%M:%S", $5, 1)
    }
  ' "$LAB_DIR/logs/report.tsv"
} > "$OUT"

rm -f "$LAB_DIR/logs/report.tsv"
cat "$OUT"
