#!/bin/sh
set -eu
PIDFILE=/var/run/mihomo-panel-uhttpd.pid
if [ -s "$PIDFILE" ]; then
    old=$(cat "$PIDFILE" 2>/dev/null || true)
    [ -n "$old" ] && kill "$old" 2>/dev/null || true
    sleep 1
fi
trap '' HUP
nohup /data/bin/dashboard-uhttpd -f -h /data/plugins/mihomo/panel -p 0.0.0.0:9092 -x /cgi-bin -D >/tmp/mihomo-panel.log 2>&1 </dev/null &
echo $! > "$PIDFILE"
