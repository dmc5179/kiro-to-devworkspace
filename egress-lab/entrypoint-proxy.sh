#!/bin/bash
# Entrypoint of the kiro-egress-proxy container (squid, foreground).
set -euo pipefail

# /var/log/squid is bind-mounted from egress-lab/logs/ on the host. Squid runs as
# its own "squid" user inside the container (uid 23, mapped to a host subuid), which
# is not the owner of the mounted directory, so for this lab the directory is made
# world-writable. The directory is gitignored; do not reuse this outside the lab.
mkdir -p /var/log/squid /var/spool/squid
chmod 0777 /var/log/squid

# -N: stay in the foreground (PID 1, so podman watches it); -d 1: level-1 debug
# output to stderr, visible with `podman logs kiro-egress-proxy`.
exec /usr/sbin/squid -N -f /etc/squid/squid.conf -d 1
