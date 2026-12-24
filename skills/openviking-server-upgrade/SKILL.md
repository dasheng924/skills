---
name: openviking-server-upgrade
description: >
  Upgrade the self-hosted OpenViking server on Tencent Cloud (124.222.71.213,
  docker container `openviking`): inspect config, pull the new image with zero
  downtime, back up data, recreate the container, verify health on both server
  and client sides, and roll back if needed. Use when the user asks to upgrade
  the OpenViking 服务端 / server / 云端部署, when `ov health` shows an outdated
  server version, or after a new OpenViking release. Runs from WSL root on the
  local Windows machine via SSH.
---

# OpenViking Server Upgrade (Tencent Cloud)

## Target facts (verified 2026-12-16)

- Host: `ubuntu@124.222.71.213` (hostname `VM-12-10-ubuntu`). WSL root's key
  `~/.ssh/id_ed25519` is authorized. Docker requires `sudo -n` (NOPASSWD).
- Deployment: plain `docker run` (NOT compose). Container `openviking`, port
  `1933:1933`, single bind `/home/ubuntu/.openviking:/app/.openviking`
  (ALL memories/data live in that host dir), restart `unless-stopped`,
  entrypoint is the image default.
- Image: `openviking-cn-beijing.cr.volces.com/volcengine/openviking:latest`
  (China mirror of ghcr.io/volcengine/openviking; ghcr is slow from this box —
  always use the volces mirror).
- Other containers on the same box (`1panel/openresty`, `frps`, `libretv`) —
  never touch them.

In the command snippets below, `ssh ...` always means
`ssh -o BatchMode=yes -o ConnectTimeout=8 ubuntu@124.222.71.213`.

## Hard rules

1. Pull the new image BEFORE stopping the old container — keeps downtime to ~1 min.
2. Back up `/home/ubuntu/.openviking` (tar) while the container is stopped and
   BEFORE `docker rm`. Confirm the backup file exists and is non-trivial in size.
3. Recreate the container with exactly the same run parameters. Record the old
   image ID first: after pulling `latest` the old image shows as `<none>` but
   stays on the host — that ID is the rollback anchor.
4. The switch phase interrupts service (~1–2 min). Tell the user before starting.
5. Client side (zcode/codex plugins in WSL, `ov` CLI) needs NO changes after a
   server upgrade — they reconnect automatically.

## Procedure

Reusable helper scripts live on the WSL side in `/root/upgrade-ov/`
(`p1-inspect.sh`, `p3-pull.sh`, `p4-switch.sh`). Copy-paste equivalents:

### Phase 1 — inspect (read-only)

```bash
ssh ... 'sudo -n docker ps --format "{{.Names}} | {{.Image}} | {{.Status}}"'
ssh ... 'sudo -n docker inspect openviking'   # parse Image / PortBindings / Binds / RestartPolicy / compose labels
ssh ... 'curl -s http://localhost:1933/health'  # current running version
```

Gotcha: if `docker inspect` ever runs without sudo it may emit a bare `[]`
before the real array — strip a leading `[]` line before JSON-parsing.

### Phase 2 — pull new image (no downtime)

```bash
ssh ... 'sudo -n docker pull openviking-cn-beijing.cr.volces.com/volcengine/openviking:latest'
ssh ... 'sudo -n docker images --format "{{.Repository}}:{{.Tag}} | {{.ID}} | {{.CreatedSince}}" | grep openviking'
```

`docker pull` is resumable; re-running after a timeout is safe and does not
affect the running container. Record the OLD image ID for rollback.

### Phase 3 — switch (~1–2 min downtime)

```bash
ssh ... 'sudo -n docker stop openviking'
ssh ... 'sudo -n tar czf /home/ubuntu/openviking-backup-$(date +%F-%H%M).tgz -C /home/ubuntu .openviking && sudo -n chown ubuntu:ubuntu /home/ubuntu/openviking-backup-*.tgz && ls -lh /home/ubuntu/openviking-backup-*.tgz | tail -2'
ssh ... 'sudo -n docker rm openviking'
ssh ... 'sudo -n docker run -d --name openviking -p 1933:1933 -v /home/ubuntu/.openviking:/app/.openviking --restart unless-stopped openviking-cn-beijing.cr.volces.com/volcengine/openviking:latest'
```

### Phase 4 — verify

```bash
ssh ... 'curl -s http://localhost:1933/health; echo; curl -s http://localhost:1933/ready | head -c 300'
ssh ... 'sudo -n docker ps --format "{{.Names}} | {{.Status}}" | grep -i viking'   # wait for (healthy), takes ~30s
ssh ... 'sudo -n docker logs openviking 2>&1 | tail -6'
# client side, in WSL as root:
ov health    # must report the NEW version + Connected (Healthy)
```

`/health` may return empty right after start — wait and retry; container state
shows `(health: starting)` before `(healthy)`.

### Rollback (only if the new version misbehaves)

```bash
ssh ... 'sudo -n docker stop openviking && sudo -n docker rm openviking'
ssh ... 'sudo -n docker run -d --name openviking -p 1933:1933 -v /home/ubuntu/.openviking:/app/.openviking --restart unless-stopped <OLD_IMAGE_ID>'
```

Reference from the 2026-12-16 upgrade (v0.5.5 → v0.5.9): new image
`ffc66cdbef73`, rollback ID `0c068e7e971a`, backup
`/home/ubuntu/openviking-backup-2026-12-16-1006.tgz`.

## Local-side gotchas (ZCode on Windows driving WSL)

- Inline `$variables` in commands passed as `wsl.exe -u root -- bash -c "..."`
  get expanded/mangled by the shell layers (Git Bash → wsl.exe → bash). Write
  commands into script files and execute the files instead — see the
  `/root/upgrade-ov/*.sh` pattern (copy from `/mnt/c/...` then
  `sed -i "s/\r$//"` to strip CRLF).
- The `\\wsl.localhost\...` UNC share is unreliable for creating new files
  (ECONNRESET); copying via `/mnt/c` always works.
- `grep` on Windows Git Bash is aliased to ugrep and can mangle arguments;
  prefer ripgrep (`rg`) or node for text extraction.

## Helper scripts (same directory as this SKILL.md)

- `scripts/p1-inspect.sh` — connectivity, docker access, container list, saves inspect.json
- `scripts/p3-pull.sh` — pre-stop image pull with old/new image IDs
- `scripts/p4-switch.sh` — stop → backup → rm → recreate → verify
