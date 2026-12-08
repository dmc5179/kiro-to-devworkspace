#!/bin/bash
# Brings up the Kiro egress lab (task C5 in docs/phase3-test-plan.md):
#   - kiro-egress-workspace: Dev Spaces UDI (uid 10001) + non-root sshd on 2022,
#     joined ONLY to the internal (no-outbound-route) network, SSH published to
#     127.0.0.1:2222 on the host
#   - kiro-egress-proxy: squid on both networks; the workspace's only path out,
#     logging every request to egress-lab/logs/access.log
# Idempotent: re-running rebuilds nothing unless --rebuild is passed and replaces
# stale containers. Generated keys land in egress-lab/.keys/ (gitignored).
set -euo pipefail

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$LAB_DIR"

# Pinned inputs (verified pulled on this machine; see README).
UDI_IMAGE="registry.redhat.io/devspaces/udi-rhel9@sha256:8e5097ec1feb967b1ef5b3d222b61226c50dc76da3b65f2a00c5321c33598a8a"
SSHD_SOURCE_IMAGE="registry.redhat.io/devspaces/code-sshd-rhel9@sha256:3d87666cb1b5528ce62a7e4ea22aa9b54e79a530c294824e0ce7636c7444a078"
WS_IMAGE="localhost/kiro-egress-workspace:latest"
PX_IMAGE="localhost/kiro-egress-proxy:latest"
INT_NET="kiro-egress-internal"
OUT_NET="kiro-egress-out"
WS_NAME="kiro-egress-workspace"
PX_NAME="kiro-egress-proxy"
SSH_PORT=2222

die() { echo "egress-lab: ERROR: $*" >&2; exit 1; }

REBUILD=0
if [ "${1:-}" = "--rebuild" ]; then REBUILD=1; fi

command -v podman >/dev/null 2>&1 || die "podman not found"
command -v ssh-keygen >/dev/null 2>&1 || die "ssh-keygen not found"
podman image exists "$UDI_IMAGE" || die "UDI image not pulled locally: $UDI_IMAGE"
podman image exists "$SSHD_SOURCE_IMAGE" || die "code-sshd image not pulled locally: $SSHD_SOURCE_IMAGE"

KEYS_DIR="$LAB_DIR/.keys"
LOGS_DIR="$LAB_DIR/logs"
mkdir -p "$KEYS_DIR" "$LOGS_DIR"
chmod 700 "$KEYS_DIR"
# squid writes access.log as its container-internal "squid" user, which maps to a
# host subuid that is not the directory owner; lab-only world-writable dir.
chmod 777 "$LOGS_DIR"

# Client keypair: the private key never leaves the host; its public half is
# injected into the container as authorized_keys.
if [ ! -f "$KEYS_DIR/id_ed25519" ]; then
  ssh-keygen -q -t ed25519 -N '' -C kiro-egress-lab -f "$KEYS_DIR/id_ed25519"
fi
chmod 600 "$KEYS_DIR/id_ed25519"
chmod 644 "$KEYS_DIR/id_ed25519.pub"

if [ "$REBUILD" = 1 ] || ! podman image exists "$WS_IMAGE"; then
  echo "[up] building $WS_IMAGE"
  podman build -f Containerfile.workspace -t "$WS_IMAGE" "$LAB_DIR" >/dev/null
fi
if [ "$REBUILD" = 1 ] || ! podman image exists "$PX_IMAGE"; then
  echo "[up] building $PX_IMAGE"
  podman build -f Containerfile.proxy -t "$PX_IMAGE" "$LAB_DIR" >/dev/null
fi

# Internal network: --internal means netavark creates the bridge with NO outbound
# NAT/route, so the workspace container physically cannot reach anything except
# its own bridge (the proxy). This is the enforcement, not a suggestion.
if ! podman network exists "$INT_NET" 2>/dev/null; then
  echo "[up] creating internal network $INT_NET (no outbound route)"
  podman network create --internal "$INT_NET" >/dev/null
fi
# Separate non-internal network for the proxy's own internet access. Deliberately
# NOT the podman default network, so down.sh/up.sh never touch the user's default.
if ! podman network exists "$OUT_NET" 2>/dev/null; then
  echo "[up] creating egress network $OUT_NET"
  podman network create "$OUT_NET" >/dev/null
fi

podman rm -f "$WS_NAME" "$PX_NAME" >/dev/null 2>&1 || true

# Render squid.conf with the current internal subnet (proxy ACL by source).
SUBNET="$(podman network inspect "$INT_NET" --format '{{(index .Subnets 0).Subnet}}')"
SQUID_CONF="$(mktemp /tmp/kiro-egress-squid.XXXXXX.conf)"
sed "s|@SUBNET@|${SUBNET}|g" "$LAB_DIR/squid.conf.tmpl" > "$SQUID_CONF"
echo "[up] internal subnet: $SUBNET -> squid.conf at $SQUID_CONF"

# Proxy: first --network is the primary (gets the default route out), the
# internal network is the second interface where workspace traffic arrives.
# --network-alias proxy makes the short name "proxy" resolve for the workspace
# container (the env vars and sshd SetEnv point at http://proxy:3128).
# :Z relabels the bind-mounted host paths for the container's SELinux domain -
# without it the container cannot write the log dir (measured: EACCES on chmod).
echo "[up] starting $PX_NAME"
podman run -d --name "$PX_NAME" \
  --network "$OUT_NET" \
  --network "$INT_NET" \
  --network-alias proxy \
  -v "$LOGS_DIR:/var/log/squid:Z" \
  -v "$SQUID_CONF:/etc/squid/squid.conf:ro,Z" \
  "$PX_IMAGE" >/dev/null

PX_UP=0
for _ in $(seq 1 20); do
  if [ "$(podman inspect -f '{{.State.Running}}' "$PX_NAME" 2>/dev/null)" != true ]; then
    break
  fi
  if podman exec "$PX_NAME" bash -c 'exec 3<>/dev/tcp/127.0.0.1/3128' 2>/dev/null; then
    PX_UP=1
    break
  fi
  sleep 1
done
if [ "$PX_UP" != 1 ]; then
  podman logs "$PX_NAME" 2>&1 | tail -5 >&2 || true
  die "proxy did not come up; debug with: podman logs $PX_NAME"
fi
echo "[up] proxy listening on 3128"

# Workspace: ONLY the internal network, uid 10001:0 (Kiro home check), SSH
# published to localhost only. Port publishing was verified to work with pasta
# even on an --internal network; if a future podman drops that, see README
# "socat fallback".
echo "[up] starting $WS_NAME"
PUBKEY="$(tr -d '\n' < "$KEYS_DIR/id_ed25519.pub")"
podman run -d --name "$WS_NAME" \
  --network "$INT_NET" \
  --user 10001:0 \
  --hostname kiro-egress-workspace \
  -p "127.0.0.1:${SSH_PORT}:2022" \
  -e "EGRESS_PUBKEY=${PUBKEY}" \
  "$WS_IMAGE" >/dev/null

SSH_UP=0
printf '[up] waiting for sshd on 127.0.0.1:%s' "$SSH_PORT"
for _ in $(seq 1 30); do
  if ssh -p "$SSH_PORT" -i "$KEYS_DIR/id_ed25519" \
      -o BatchMode=yes -o ConnectTimeout=2 \
      -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      "user@127.0.0.1" true 2>/dev/null; then
    SSH_UP=1
    break
  fi
  printf '.'
  sleep 1
done
if [ "$SSH_UP" != 1 ]; then
  echo
  die "ssh did not come up; debug with: podman logs $WS_NAME && podman logs $PX_NAME"
fi
echo " up"

cat <<EOF

============================================================
 Kiro egress lab is UP (everything it sends out is logged)
------------------------------------------------------------
 ssh test from the host:
   ssh -p ${SSH_PORT} -i ${KEYS_DIR}/id_ed25519 \\
     -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \\
     user@127.0.0.1

 In Kiro: Ctrl+Shift+P -> "Kiro: Connect to Host..." ->
   "Add New SSH Host..." -> paste:
   ssh user@127.0.0.1 -p ${SSH_PORT} -i ${KEYS_DIR}/id_ed25519

 or add to ~/.ssh/config:
   Host kiro-egress-lab
     HostName 127.0.0.1
     Port ${SSH_PORT}
     User user
     IdentityFile ${KEYS_DIR}/id_ed25519
     IdentitiesOnly yes

 Then: open /home/user, open a terminal, use the Kiro agent.
 Report what it contacted:   bash egress-lab/report.sh
 Tear down:                  bash egress-lab/down.sh
 Logs: egress-lab/logs/access.log (squid), podman logs ${WS_NAME}
============================================================
EOF
