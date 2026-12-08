# Kiro egress lab (task C5)

A local, rootless-podman "workspace" that mimics an OpenShift Dev Spaces workspace
closely enough for **Kiro's built-in Remote SSH** ("Kiro: Connect to Host…"), with
**all** of the container's outbound traffic forced through a logging HTTP proxy.
After a real Kiro session, `report.sh` lists every external hostname the Kiro
remote extension host (REH) and the Kiro agent contacted. That list becomes the
egress allowlist for the cluster work (C17 EgressFirewall) and
`docs/research/kiro-egress.md`.

## Why this design

The UDI as shipped fails two of Kiro's remote-host checks (`docs/research/udi-kiro-remote-requirements.md`):

- `/home/user` is mode 770 (group-writable) and Kiro's built-in remote rejects any
  `$HOME` with `mode & 022` or not owned by the running uid. The lab therefore runs
  the container as **uid 10001** (the uid that owns `/home/user` in the UDI, also the
  Dev Spaces workspace-user convention) and sets `/home/user` to **750**.
- The UDI ships no `sshd`. The lab copies the sshd binaries Dev Spaces itself stages
  (`/sshd-staging/ubi9` in `registry.redhat.io/devspaces/code-sshd-rhel9`, digest
  `3d87666c…`) into the image. Chosen over `dnf install openssh-server` because the
  UDI has no RHEL entitlement certificates and UBI repos may not carry
  openssh-server; this path needs no dnf at all. Verified: the staged binaries
  (OpenSSH 9.9p1) resolve all shared libraries against the UDI's own `/lib64`.

## Architecture

```
      host (Fedora 44, rootless podman + pasta)
      |
      |  ssh 127.0.0.1:2222  (published by the workspace container)
      v
+---------------------------------------------------------------+
| kiro-egress-workspace                                          |
| UDI (pinned 8e5097ec…), --user 10001:0                         |
| /home/user 750 user(10001):0                                   |
| sshd (from code-sshd /sshd-staging) on 2022, key-only,         |
|   SetEnv HTTP(S)_PROXY=http://proxy:3128 in every session      |
|                                                                |
|   network: kiro-egress-internal  (--internal: bridge with      |
|   NO outbound NAT/route -> direct egress physically blocked)   |
+---------------------------------------------------------------+
          |  HTTP proxy env / all traffic
          v
+---------------------------------------------------------------+
| kiro-egress-proxy (squid 5.5 on UBI 9 minimal)                 |
| listens 3128 on both networks                                  |
| ACL: source = internal subnet only                             |
| CONNECT only to 443; plain HTTP only to 80                     |
| every request logged to egress-lab/logs/access.log             |
|                                                                |
|   networks: kiro-egress-internal + kiro-egress-out (default-   |
|   route network for the proxy's own internet access)           |
+---------------------------------------------------------------+
          |
          v
      internet (registry.redhat.io credentials not needed at runtime)
```

Enforcement, not convention:

- The workspace container joins **only** `kiro-egress-internal`, created with
  `podman network create --internal` (no outbound route). A plain
  `curl --noproxy '*' https://example.com` from inside dies - verified in the
  acceptance check below.
- Squid applies its source ACL (internal subnet only) and port policy
  (CONNECT to 443 only, plain HTTP to 80 only); the deny rules precede the allow.
- Proxy env (`HTTP_PROXY`/`HTTPS_PROXY` + lowercase, `NO_PROXY=localhost,127.0.0.1,::1`)
  is injected three ways: baked into the image for interactive shells
  (`/home/user/.proxy-env`, sourced from `.bashrc`/`.bash_profile`), via
  `sshd_config SetEnv` (authoritative for the non-interactive SSH exec sessions
  that install and run the Kiro REH - those read no dotfiles), and
  `podman run -e` for PID 1. Kiro-side `kiroRemote.httpProxy`/`httpsProxy`
  settings are not needed with these in place; set them only if Kiro still
  bypasses the env (check the squid log afterwards).

Deviations from the original plan, with reasons:

- The proxy joins a dedicated non-internal network `kiro-egress-out` instead of the
  podman default network, so `down.sh`/`up.sh` never mutate the user's default
  network. Functionally identical (NAT egress for the proxy itself).
- SSH is published directly by the workspace container
  (`-p 127.0.0.1:2222:2022`). Measured: port publishing with pasta works even on
  an `--internal` network (host listener came up and SSH answered). If a future
  podman changes that, fallback: install `socat` into the proxy image (present in
  UBI AppStream, verified installable) and forward
  `127.0.0.1:2222 -> workspace:2022` from the proxy container, which is on both
  networks.
- `egress-lab/logs/` is chmod 777 on the host: squid writes the log as its
  container-internal `squid` user (mapped to a host subuid that does not own the
  bind-mounted directory). Lab-only; the directory is gitignored.

## Exact steps for the human (Dan)

Prerequisites: rootless podman logged in to registry.redhat.io, with the two
pinned images pulled (`udi-rhel9@sha256:8e5097ec…` and
`code-sshd-rhel9@sha256:3d87666c…`). `up.sh` checks both and fails with a clear
message if missing. Everything runs from the repo root.

1. **Bring the lab up** (builds images on first run, prints the exact ssh
   command and an `~/.ssh/config` snippet):

   ```
   bash egress-lab/up.sh
   ```

2. **Connect Kiro** (desktop, NOT Kiro CLI; do not run Kiro from this repo's
   scripts - this is a manual step):

   - `Ctrl+Shift+P` -> **"Kiro: Connect to Host…"**
   - **"Add New SSH Host…"**
   - paste the `ssh user@127.0.0.1 -p 2222 -i <repo>/egress-lab/.keys/id_ed25519`
     command that `up.sh` printed (or use the `Host kiro-egress-lab` config
     snippet) and save it to your `~/.ssh/config`
   - connect to `kiro-egress-lab`. Accept the host key - it changes every
     `down.sh`/`up.sh` cycle because keys are regenerated on purpose.

3. **Sign in** in the remote window if Kiro asks (AWS Builder ID). The remote
   window has its own sign-in and chat history.

4. **Open `/home/user`** as the workspace folder, then **open a terminal** in
   Kiro. Sanity: `hostname` prints the container name (`kiro-egress-workspace`).

5. **Use the Kiro agent**: ask a trivial question and let it create a small file
   in `/home/user` (e.g. "create hello.txt containing hello"). This is what
   triggers the agent-side endpoints you want in the allowlist.

6. **Report what it contacted** (from the host):

   ```
   bash egress-lab/report.sh
   ```

   Writes and prints `egress-lab/logs/report.md`:
   `Host | Port | Requests | First seen (UTC) | Last seen (UTC)`.

7. **Tear down** when done:

   ```
   bash egress-lab/down.sh
   ```

   Removes containers, networks and generated keys; **keeps** `logs/`.

Notes for interpreting the report:

- `CONNECT` rows are HTTPS tunnels (`host:443`) - REH and agent traffic. Plain
  `GET`/`POST` rows are plain-HTTP requests. The log records hostnames only;
  squid does **not** intercept TLS (no MITM, no CA install needed), so nothing
  should break certificate-wise.
- DNS is resolved inside the container via podman's DNS (aardvark) and does not
  go through the proxy, so the report cannot show DNS servers; it shows the
  hosts applications asked for, which is what an allowlist needs.
- Some Kiro traffic may originate from the desktop side (the local Kiro client
  talking to AWS directly) and will never appear here. This lab measures
  **container-side** egress only.

## Troubleshooting: if Kiro rejects the host

| Symptom | Check | Fix |
|---|---|---|
| Home-permission message ("not owned by user" / "too open") | `ssh … 'stat -c "%a %U" $HOME'` must print `750 user` | Re-run `bash egress-lab/up.sh` (the entrypoint re-enforces 750); if it still shows something else, `podman exec -it kiro-egress-workspace chmod 750 /home/user` as a stopgap and file what you saw |
| Disk-space message (Kiro wants >= 4 GiB free in `$HOME`) | `ssh … 'df -h $HOME \| tail -1'` | Free podman storage (`podman system df`, `podman system prune`) - `$HOME` sits on the host overlay fs |
| Missing-tool message (sh, stat, which, flock, tar, gzip, sha256sum, diff, find, id, sort, readlink) | `ssh … 'for t in sh stat which flock tar gzip sha256sum diff find id sort readlink; do command -v $t >/dev/null && echo "OK $t" \|\| echo "MISSING $t"; done'` | All ship in the pinned UDI; a MISSING means the image changed - re-pin the digest |
| "Connection refused" on 2222 | `podman ps`, `podman logs kiro-egress-workspace` | `up.sh` waits for sshd before printing info; if it failed, rebuild: `bash egress-lab/up.sh --rebuild` |
| Everything times out (even ssh) | `podman network ls`, look for `kiro-egress-internal` | `bash egress-lab/down.sh && bash egress-lab/up.sh` |
| Kiro cannot download the REH | `egress-lab/logs/access.log` shows no `prod.download.desktop.kiro.dev` CONNECT | Proxy env is injected by `SetEnv` (see `sshd_config`); if a Kiro version ignores it, set `kiroRemote.httpProxy`/`kiroRemote.httpsProxy` to `http://proxy:3128` in Kiro's remote settings and retry |

## Files

| File | Purpose |
|---|---|
| `up.sh` | Idempotent bring-up: keys, networks, image builds, containers, sshd wait |
| `down.sh` | Removes containers, networks, generated keys; keeps `logs/` |
| `report.sh` | `access.log` -> `logs/report.md` (host/port/count/first/last). Reads the host log file when it is readable, else pulls it via `podman exec` - squid writes the file as its container uid, which the host user cannot read directly |
| `Containerfile.workspace` | UDI + staged sshd + passwd/HOME fixes, runs as 10001 |
| `Containerfile.proxy` | UBI 9 minimal + squid from UBI AppStream |
| `sshd_config` | Non-root sshd on 2022, key-only, `SetEnv` proxy env |
| `entrypoint-workspace.sh` | HOME 750, authorized_keys, host key, `exec sshd` |
| `entrypoint-proxy.sh` | Foreground squid, world-writable log mount |
| `squid.conf.tmpl` | ACL/port policy + the `kiro_egress` log format (rendered by `up.sh`) |
| `.keys/`, `logs/` | Generated (gitignored): SSH keys; squid access log + `report.md` |

## Note: adding the host in Kiro

Kiro's "Add New SSH Host…" box rejects (turns red on) an `ssh ... -i <keyfile>` command line. Add a
`Host kiro-egress-lab` block to `~/.ssh/config` instead (the snippet `up.sh` prints), and add
`UserKnownHostsFile <repo>/egress-lab/.keys/known_hosts` so the regenerated host key stays out of
your main known_hosts. Then pick `kiro-egress-lab` from "Kiro: Connect to Host…". The UDI has no
`hostname` binary; use `uname -n` to confirm where the terminal runs.
