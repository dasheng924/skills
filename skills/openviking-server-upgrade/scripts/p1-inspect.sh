#!/bin/bash
set -u
SSHOPTS="-o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new"
R="ubuntu@124.222.71.213"
WORK=/root/upgrade-ov

echo "=== connectivity ==="
ssh $SSHOPTS $R 'echo "CONNECTED: $(whoami)@$(hostname)"'

echo "=== docker access test ==="
ssh $SSHOPTS $R 'docker ps >/dev/null 2>&1 && echo "docker: direct OK" || (sudo -n docker ps >/dev/null 2>&1 && echo "docker: via sudo NOPASSWD" || echo "docker: FAILED")'

echo "=== containers ==="
ssh $SSHOPTS $R '(docker ps 2>/dev/null || sudo -n docker ps) --format "{{.Names}} | {{.Image}} | {{.Status}}"'

echo "=== find viking container ==="
C=$(ssh $SSHOPTS $R '(docker ps --format "{{.Names}}" 2>/dev/null || sudo -n docker ps --format "{{.Names}}")' | grep -i viking | head -1)
echo "CONTAINER: [$C]"
[ -z "$C" ] && { echo "no viking container found"; exit 1; }
echo "$C" > $WORK/container.name

echo "=== save inspect json ==="
ssh $SSHOPTS $R "(docker inspect $C 2>/dev/null || sudo -n docker inspect $C)" > $WORK/inspect.json
wc -c $WORK/inspect.json
