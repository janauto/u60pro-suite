#!/bin/bash
# Verify live health of U60 Pro Suite deployment (read-only)
set -euo pipefail

U60_HOST="${U60_HOST:-192.168.0.1}"
U60_PORT="${U60_PORT:-2222}"
U60_USER="${U60_USER:-root}"
SSH_KEY="${U60_SSH_KEY:-$HOME/.ssh/id_ed25519}"

SSH_OPTS=(-p "$U60_PORT" -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=accept-new)
[ -f "$SSH_KEY" ] && SSH_OPTS+=(-i "$SSH_KEY" -o IdentitiesOnly=yes)

ssh "${SSH_OPTS[@]}" "${U60_USER}@${U60_HOST}" '
set -e
sh -n /etc/rc.local
PID=$(pidof u60pro-devui | awk "{print \$1}")
[ -n "$PID" ] || { echo "FAIL: u60pro-devui not running" >&2; exit 1; }
RSS=$(awk "/^VmRSS:/{print \$2}" /proc/$PID/status)
echo "OK u60pro-devui PID=$PID RSS=${RSS}kB"

QPID=$(cat /var/run/u60-quota.pid 2>/dev/null || true)
[ -n "$QPID" ] && kill -0 "$QPID" 2>/dev/null || { echo "FAIL: quota daemon not running" >&2; exit 1; }
echo "OK quota-daemon PID=$QPID"

curl -fsS -m 3 "http://127.0.0.1:9092/cgi-bin/extras.cgi?action=status" | grep -q "\"ok\":true"
echo "OK web-console :9092"

curl -fsS -m 3 -I "http://127.0.0.1:9092/wallpapers/00-vangogh-sunflower.jpg" | grep -q "200 OK"
echo "OK theme-store thumbnails"

echo "SMOKE-TEST-PASSED"
'
