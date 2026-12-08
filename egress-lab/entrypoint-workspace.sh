#!/bin/bash
# Entrypoint of the kiro-egress-workspace container. Runs as uid 10001 (set via
# `podman run --user 10001:0` and the image's USER directive): it prepares $HOME
# for Kiro's built-in remote, installs the lab client key, and execs sshd.
set -euo pipefail

export HOME="${HOME:-/home/user}"

# Kiro's built-in remote refuses a $HOME that is not owned by the current uid or
# that has group/other write bits (mode & 022). The image build leaves it at
# 750 user(10001):0; enforce again at start in case anything changed it.
chmod 750 "$HOME"

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
touch "$HOME/.ssh/authorized_keys"
chmod 600 "$HOME/.ssh/authorized_keys"
if [ -n "${EGRESS_PUBKEY:-}" ]; then
  printf '%s\n' "$EGRESS_PUBKEY" > "$HOME/.ssh/authorized_keys"
fi

# sshd host key under /tmp: a non-root sshd cannot use /etc/ssh, and the lab
# intentionally regenerates keys on every `up.sh` (down.sh deletes .keys/).
install -d -m 700 /tmp/egress-ssh
if [ ! -f /tmp/egress-ssh/ssh_host_ed25519_key ]; then
  /opt/sshd/ssh-keygen -q -N '' -t ed25519 -f /tmp/egress-ssh/ssh_host_ed25519_key
fi
chmod 600 /tmp/egress-ssh/ssh_host_ed25519_key

echo "[egress-lab] starting sshd: uid=$(id -u) home=$HOME port=2022"
exec /opt/sshd/sshd -D -e -f /opt/sshd/sshd_config
