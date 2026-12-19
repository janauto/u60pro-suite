#!/bin/bash
# U60 Pro (MU5250) One-Command Automated Deployment Script
# Pure /data overlay — never touches firmware partitions or disables stock daemons.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
U60_HOST="${U60_HOST:-192.168.0.1}"
U60_PORT="${U60_PORT:-2222}"
U60_USER="${U60_USER:-root}"
SSH_KEY="${U60_SSH_KEY:-$HOME/.ssh/id_ed25519}"
SKIP_BUILD="${SKIP_BUILD:-0}"
INSTALL_MIHOMO_BIN="${INSTALL_MIHOMO_BIN:-0}"
MIHOMO_VER="${MIHOMO_VER:-v1.19.35}"

SSH_OPTS=(
  -p "$U60_PORT"
  -o BatchMode=yes
  -o ConnectTimeout=8
  -o StrictHostKeyChecking=accept-new
)
[ -f "$SSH_KEY" ] && SSH_OPTS+=(-i "$SSH_KEY" -o IdentitiesOnly=yes)

rsh() { ssh "${SSH_OPTS[@]}" "${U60_USER}@${U60_HOST}" "$@"; }
push_file() {
  local src="$1" dst="$2" mode="${3:-644}"
  rsh "mkdir -p '$(dirname "$dst")' && cat > '${dst}.new' && chmod $mode '${dst}.new' && mv -f '${dst}.new' '$dst'" < "$src"
}

echo "=== [1/6] Preflight check on ${U60_USER}@${U60_HOST}:${U60_PORT} ==="
rsh 'uname -a; df -h /data /tmp | tail -n +2'

echo "=== [2/6] Build static ARM64 u60pro-devui (-O3) ==="
BIN="$REPO_ROOT/devui/u60pro-devui.arm64"
if [ "$SKIP_BUILD" != "1" ] || [ ! -x "$BIN" ]; then
  bash "$REPO_ROOT/devui/scripts/build_zig_arm64.sh"
fi
[ -x "$BIN" ] || { echo "ERROR: Missing $BIN" >&2; exit 1; }

echo "=== [3/6] Deploy touchscreen DevUI, Theme Store & wallpapers ==="
rsh 'mkdir -p /data/plugins/u60pro-devui/ui/functions /data/plugins/u60pro-devui/ui/subpages /data/plugins/u60pro-devui/wallpapers'
(
  cd "$REPO_ROOT/devui/ui"
  COPYFILE_DISABLE=1 tar cf - .
) | rsh 'tar xf - -C /data/plugins/u60pro-devui/ui && chmod +x /data/plugins/u60pro-devui/ui/functions/*.sh 2>/dev/null || true'
(
  cd "$REPO_ROOT/devui/wallpapers"
  COPYFILE_DISABLE=1 tar cf - .
) | rsh 'tar xf - -C /data/plugins/u60pro-devui/wallpapers && rm -f /data/plugins/u60pro-devui/wallpapers/._*'

push_file "$REPO_ROOT/devui/scripts/start.sh" "/data/plugins/u60pro-devui/start.sh" 755
push_file "$BIN" "/data/plugins/u60pro-devui/u60pro-devui.staging" 755

echo "=== [4/6] Deploy Mihomo scripts, Web Console (:9092), Wi-Fi Relay, Quota & SMS Forwarder ==="
for f in build_configs.sh ctl.sh nodes.sh forwarding.sh start_panel.sh; do
  push_file "$REPO_ROOT/plugins/mihomo/$f" "/data/plugins/mihomo/$f" 755
done
push_file "$REPO_ROOT/plugins/mihomo/residential.env.example" "/data/plugins/mihomo/residential.env.example" 600
push_file "$REPO_ROOT/plugins/mihomo/panel/index.html" "/data/plugins/mihomo/panel/index.html" 644
push_file "$REPO_ROOT/plugins/mihomo/panel/extras.html" "/data/plugins/mihomo/panel/extras.html" 644
for f in proxy.cgi relay.cgi extras.cgi; do
  push_file "$REPO_ROOT/plugins/mihomo/panel/cgi-bin/$f" "/data/plugins/mihomo/panel/cgi-bin/$f" 755
done
push_file "$REPO_ROOT/plugins/wifi-relay/relay.sh" "/data/plugins/wifi-relay/relay.sh" 755
push_file "$REPO_ROOT/plugins/wifi-relay/dhcp-hook.sh" "/data/plugins/wifi-relay/dhcp-hook.sh" 755
push_file "$REPO_ROOT/plugins/quota/quota.sh" "/data/plugins/quota/quota.sh" 755
push_file "$REPO_ROOT/plugins/sms-forwarder/forwarder.sh" "/data/plugins/sms-forwarder/forwarder.sh" 755

if [ "$INSTALL_MIHOMO_BIN" = "1" ]; then
  echo "=== [4b] Download official Mihomo ${MIHOMO_VER} ARM64 binary ==="
  TMPM="$(mktemp -d)"
  curl -fsSL "https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_VER}/mihomo-linux-arm64-${MIHOMO_VER}.gz" -o "$TMPM/mihomo.gz"
  gunzip -f "$TMPM/mihomo.gz"
  push_file "$TMPM/mihomo" "/data/plugins/mihomo/mihomo" 755
  rm -rf "$TMPM"
fi

echo "=== [5/6] Configure idempotent /etc/rc.local autostart & start services ==="
rsh '
set -e
ln -sfn /data/plugins/u60pro-devui/wallpapers /data/plugins/mihomo/panel/wallpapers

# Apply default Van Gogh Sunflowers + airy frosted blend if no wallpaper.conf exists yet
if [ ! -f /data/plugins/u60pro-devui/wallpaper.conf ]; then
  sh /data/plugins/u60pro-devui/ui/functions/wallpaper.sh gseam
  sh /data/plugins/u60pro-devui/ui/functions/wallpaper.sh apply sunflower both
fi

# Atomically swap u60pro-devui binary
killall u60pro-devui 2>/dev/null || true
sleep 1
mv -f /data/plugins/u60pro-devui/u60pro-devui.staging /data/plugins/u60pro-devui/u60pro-devui

# Idempotent /etc/rc.local registration (validated via sh -n!)
cp -f /etc/rc.local /etc/rc.local.bak.u60suite
awk '\''
/u60pro-suite-autostart-begin/,/u60pro-suite-autostart-end/ { next }
/^exit 0$/ {
  print "# u60pro-suite-autostart-begin"
  print "sh /data/plugins/u60pro-devui/start.sh boot >/tmp/u60-devui-boot.log 2>&1 &"
  print "sh /data/plugins/mihomo/start_panel.sh >/dev/null 2>&1 &"
  print "sh /data/plugins/quota/quota.sh start >/dev/null 2>&1 &"
  print "sh /data/plugins/sms-forwarder/forwarder.sh boot >/dev/null 2>&1 &"
  print "sh /data/plugins/mihomo/ctl.sh boot >/dev/null 2>&1 &"
  print "# u60pro-suite-autostart-end"
}
{ print }
'\'' /etc/rc.local > /etc/rc.local.tmp
sh -n /etc/rc.local.tmp
mv -f /etc/rc.local.tmp /etc/rc.local
chmod +x /etc/rc.local

# Start/reload all services
sh /data/plugins/u60pro-devui/start.sh
sh /data/plugins/mihomo/start_panel.sh
sh /data/plugins/quota/quota.sh stop 2>/dev/null || true
sh /data/plugins/quota/quota.sh start
sh /data/plugins/sms-forwarder/forwarder.sh boot || true
'

echo "=== [6/6] Running smoke test ==="
bash "$REPO_ROOT/scripts/smoke_test.sh"
