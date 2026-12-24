#!/bin/bash
set -e
SSHOPTS="-o BatchMode=yes -o ConnectTimeout=8"
R="ubuntu@124.222.71.213"

echo "=== [1/2] current health & image ==="
ssh $SSHOPTS $R 'curl -s http://localhost:1933/health | head -c 200; echo'
ssh $SSHOPTS $R 'sudo -n docker images --format "{{.Repository}}:{{.Tag}} | {{.ID}} | {{.CreatedSince}}" | grep openviking'

echo "=== [2/2] pull latest image (volces mirror) ==="
ssh $SSHOPTS $R 'sudo -n docker pull openviking-cn-beijing.cr.volces.com/volcengine/openviking:latest 2>&1 | tail -5'
ssh $SSHOPTS $R 'sudo -n docker images --format "{{.Repository}}:{{.Tag}} | {{.ID}} | {{.CreatedSince}}" | grep openviking'
echo "PULL-DONE"
