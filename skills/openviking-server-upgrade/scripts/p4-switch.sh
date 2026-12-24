#!/bin/bash
set -e
SSHOPTS="-o BatchMode=yes -o ConnectTimeout=8"
R="ubuntu@124.222.71.213"

echo "=== [1/5] stop container ==="
ssh $SSHOPTS $R 'sudo -n docker stop openviking'

echo "=== [2/5] backup data ==="
ssh $SSHOPTS $R 'sudo -n tar czf /home/ubuntu/openviking-backup-$(date +%F-%H%M).tgz -C /home/ubuntu .openviking && sudo -n chown ubuntu:ubuntu /home/ubuntu/openviking-backup-*.tgz && ls -lh /home/ubuntu/openviking-backup-*.tgz | tail -2'

echo "=== [3/5] remove old container ==="
ssh $SSHOPTS $R 'sudo -n docker rm openviking'

echo "=== [4/5] start new container (same params) ==="
ssh $SSHOPTS $R 'sudo -n docker run -d --name openviking -p 1933:1933 -v /home/ubuntu/.openviking:/app/.openviking --restart unless-stopped openviking-cn-beijing.cr.volces.com/volcengine/openviking:latest'

echo "=== [5/5] wait & verify ==="
sleep 15
ssh $SSHOPTS $R 'curl -s http://localhost:1933/health; echo'
ssh $SSHOPTS $R 'curl -s http://localhost:1933/ready | head -c 300; echo'
ssh $SSHOPTS $R 'sudo -n docker ps --format "{{.Names}} | {{.Image}} | {{.Status}}" | grep -i viking'
ssh $SSHOPTS $R 'sudo -n docker logs openviking 2>&1 | tail -6'
echo "SWITCH-DONE"
