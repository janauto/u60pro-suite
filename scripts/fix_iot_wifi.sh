#!/bin/bash
# Fix 2.4GHz IoT devices (e.g., smart charms / ESP32 / sensors) repeatedly disconnecting
# every ~30s due to ZTE Band Steering (lbd / zte_wifi_bs.sh).
set -euo pipefail

U60_HOST="${U60_HOST:-192.168.0.1}"
U60_PORT="${U60_PORT:-2222}"
U60_USER="${U60_USER:-root}"
SSH_KEY="${U60_SSH_KEY:-$HOME/.ssh/id_ed25519}"
IOT_MAC="${1:-}"

SSH_OPTS=(-p "$U60_PORT" -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=accept-new)
[ -f "$SSH_KEY" ] && SSH_OPTS+=(-i "$SSH_KEY" -o IdentitiesOnly=yes)

ssh "${SSH_OPTS[@]}" "${U60_USER}@${U60_HOST}" "
uci set wireless.zte_mbb.lbd='0'
uci commit wireless
killall zte_wifi_bs.sh 2>/dev/null || true
if [ -n '$IOT_MAC' ]; then
  mkdir -p /etc_rw/config
  grep -qi '$IOT_MAC' /etc_rw/config/mac_record_2g 2>/dev/null || echo '$IOT_MAC' >> /etc_rw/config/mac_record_2g
fi
echo 'Band steering disabled (wireless.zte_mbb.lbd=0). 2.4G IoT clients will stay connected stably.'
"
