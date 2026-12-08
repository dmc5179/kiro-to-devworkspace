#!/bin/bash
# Tears the Kiro egress lab down: removes both containers and both networks and
# the generated SSH keys. Keeps egress-lab/logs/ (the egress evidence).
set -euo pipefail

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

podman rm -f kiro-egress-workspace kiro-egress-proxy >/dev/null 2>&1 || true
podman network rm kiro-egress-internal kiro-egress-out >/dev/null 2>&1 || true
rm -rf "$LAB_DIR/.keys"

echo "[down] removed containers, networks and generated keys"
echo "[down] logs kept in $LAB_DIR/logs (run egress-lab/report.sh for the summary)"
echo "[down] images kept; remove with: podman rmi localhost/kiro-egress-workspace localhost/kiro-egress-proxy"
