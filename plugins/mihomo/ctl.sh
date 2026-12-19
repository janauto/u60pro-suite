#!/bin/sh
set -eu

BASE="/data/plugins/mihomo"
BIN="$BASE/mihomo"
PIDFILE="/var/run/u60pro-mihomo.pid"
LOGFILE="/tmp/u60pro-mihomo.log"
MODEFILE="$BASE/current_mode"
AUTOFILE="$BASE/autostart"
SUBURL="$BASE/sub_url.txt"
SUBRAW="$BASE/sub_raw.yaml"
LOCKDIR="$BASE/.ctl.lock"

acquire_lock() {
    i=0
    while ! mkdir "$LOCKDIR" 2>/dev/null; do
        i=$((i + 1))
        [ "$i" -lt 20 ] || { rm -rf "$LOCKDIR"; mkdir "$LOCKDIR" 2>/dev/null || true; break; }
        sleep 1
    done
    trap 'rm -rf "$LOCKDIR"' EXIT
}

is_running() {
    [ -s "$PIDFILE" ] || return 1
    pid=$(cat "$PIDFILE" 2>/dev/null || true)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ -e "/proc/$pid/exe" ]
}

stop_mihomo() {
    sh "$BASE/forwarding.sh" stop >/dev/null 2>&1 || true
    if is_running; then
        pid=$(cat "$PIDFILE")
        kill -TERM "$pid" 2>/dev/null || true
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 10 ]; do
            sleep 1
            i=$((i + 1))
        done
        kill -KILL "$pid" 2>/dev/null || true
    fi
    rm -f "$PIDFILE"
    sh "$BASE/forwarding.sh" stop >/dev/null 2>&1 || true
}

start_mode() {
    mode="${1:-residential}"
    case "$mode" in
        residential) cfg="$BASE/config_residential.yaml" ;;
        airport) cfg="$BASE/config_airport.yaml" ;;
        *) echo "Unsupported mode: $mode" >&2; exit 2 ;;
    esac
    [ -s "$cfg" ] || { echo "Missing config: $cfg" >&2; exit 1; }
    "$BIN" -t -d "$BASE" -f "$cfg" >/tmp/mihomo-check.log 2>&1 || { cat /tmp/mihomo-check.log >&2; exit 1; }
    stop_mihomo
    ln -sfn "$cfg" "$BASE/config.yaml"
    printf '%s\n' "$mode" > "$MODEFILE"
    trap '' HUP
    nohup "$BIN" -d "$BASE" -f "$BASE/config.yaml" </dev/null >"$LOGFILE" 2>&1 &
    echo $! > "$PIDFILE"
    i=0
    while [ "$i" -lt 15 ]; do
        if is_running && ip link show mihomo0 >/dev/null 2>&1; then
            break
        fi
        sleep 1
        i=$((i + 1))
    done
    if ! is_running; then
        stop_mihomo
        tail -n 20 "$LOGFILE" >&2 || true
        echo "Mihomo failed to start" >&2
        exit 1
    fi
    sh "$BASE/forwarding.sh" sync
    echo "started:$mode"
}

update_sub() {
    [ -s "$SUBURL" ] || { echo "Missing $SUBURL" >&2; exit 1; }
    url=$(tr -d '\r\n' < "$SUBURL")
    tmp="$SUBRAW.new"
    curl -fsSLk --connect-timeout 15 --max-time 45 -A "clash-verge/v2.0.0" -o "$tmp" "$url"
    grep -q "^proxies:" "$tmp" || { rm -f "$tmp"; echo "Invalid subscription YAML" >&2; exit 1; }
    chmod 600 "$tmp"
    mv -f "$tmp" "$SUBRAW"
    MIHOMO_BASE="$BASE" sh "$BASE/build_configs.sh"
    if is_running; then
        cur=$(cat "$MODEFILE" 2>/dev/null || echo residential)
        start_mode "$cur"
    else
        echo "updated_sub_only"
    fi
}

status_json() {
    run="false"
    pid="0"
    mem_mb="0"
    mode="off"
    tun="false"
    if is_running; then
        run="true"
        pid=$(cat "$PIDFILE" 2>/dev/null || echo 0)
        rss_kb=$(awk '/^VmRSS:/ {print $2; exit}' "/proc/$pid/status" 2>/dev/null || echo 0)
        mem_mb=$(awk -v k="${rss_kb:-0}" 'BEGIN {printf "%.1f", k/1024}')
        mode=$(cat "$MODEFILE" 2>/dev/null || echo residential)
        ip link show mihomo0 >/dev/null 2>&1 && tun="true"
    fi
    last_mode=$(cat "$MODEFILE" 2>/dev/null || echo residential)
    auto="false"
    [ -f "$AUTOFILE" ] && auto="true"
    nodes=$(grep -c "^\s*- { name:" "$BASE/config_residential.yaml" 2>/dev/null || echo 0)
    sub_time=$(date -r "$SUBRAW" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "unknown")
    printf '{"running":%s,"mode":"%s","last_mode":"%s","autostart":%s,"tun":%s,"pid":%s,"mem_mb":%s,"nodes":%s,"sub_updated":"%s"}\n' \
        "$run" "$mode" "$last_mode" "$auto" "$tun" "$pid" "$mem_mb" "$nodes" "$sub_time"
}

cmd="${1:-status}"
case "$cmd" in
    status)
        status_json
        ;;
    start)
        acquire_lock
        start_mode "${2:-residential}"
        ;;
    stop)
        acquire_lock
        stop_mihomo
        echo "stopped"
        ;;
    autostart)
        acquire_lock
        if [ "${2:-off}" = "on" ]; then
            touch "$AUTOFILE"
            echo "autostart:on"
        else
            rm -f "$AUTOFILE"
            echo "autostart:off"
        fi
        ;;
    boot)
        [ -f "$AUTOFILE" ] || exit 0
        acquire_lock
        last=$(cat "$MODEFILE" 2>/dev/null || echo residential)
        start_mode "$last"
        ;;
    update_sub)
        acquire_lock
        update_sub
        ;;
    *)
        echo "Usage: $0 {status|start residential|start airport|stop|autostart on|off|boot|update_sub}" >&2
        exit 2
        ;;
esac
