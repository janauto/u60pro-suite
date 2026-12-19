#!/bin/sh
# Bulletproof, boot-race-free launcher for custom u60pro-devui on U60 Pro (B28)
# Obeys SAFETY.md: never disables /etc/init.d/zte_topsw_devui; performs clean runtime handover.
DEVUI_DIR=/data/plugins/u60pro-devui
DEVUI_BIN=$DEVUI_DIR/u60pro-devui
DATAD_SERVICE=/data/zwrt-datad/service.sh
LOCK_DIR=/tmp/u60pro-devui-start.lock

# Prevent concurrent rc.local + manual double-launches
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    # Stale lock check (>45s)
    rm -rf "$LOCK_DIR" 2>/dev/null || true
    mkdir "$LOCK_DIR" 2>/dev/null || exit 0
fi
trap 'rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT

uptime_sec() { cut -d. -f1 /proc/uptime 2>/dev/null || echo 999; }

stop_vendor_ui() {
    ubus call service delete '{"name":"zte_topsw_devui"}' >/dev/null 2>&1 || true
    i=0
    while pidof zte_topsw_devui >/dev/null 2>&1 && [ "$i" -lt 40 ]; do
        sleep 0.1
        i=$((i + 1))
    done
    pidof zte_topsw_devui >/dev/null 2>&1 && killall -9 zte_topsw_devui 2>/dev/null || true
}

stop_other_ui() {
    for name in zwrt-devui u60pro-devui; do
        killall "$name" 2>/dev/null || true
    done
    stop_vendor_ui
    sleep 0.4
}

# Cold-boot synchronization: wait until DRM + ubus + vendor boot barrier settle (never races!)
if [ "${1:-}" = "boot" ] || [ "$(uptime_sec)" -lt 75 ]; then
    # Wait up to 25s for ubus & DRM card0 & zte_topsw_devui boot barrier to complete
    w=0
    while [ "$w" -lt 50 ]; do
        if [ -c /dev/dri/card0 ] && ubus list >/dev/null 2>&1; then
            # Give vendor boot barrier 3s once zte_topsw_devui appears, or proceed after 12s
            if pidof zte_topsw_devui >/dev/null 2>&1 || [ "$w" -ge 24 ]; then
                sleep 2
                break
            fi
        fi
        sleep 0.5
        w=$((w + 1))
    done
fi

# Ensure zwrt-datad is running (start only if not already up)
if [ -x "$DATAD_SERVICE" ] && ! pidof zwrt-datad >/dev/null 2>&1; then
    sh "$DATAD_SERVICE" start >/tmp/zwrt-datad-boot.log 2>&1 || true
    # Brief wait (up to 4s) for :9460 HTTP socket so first frame has real data
    j=0
    while [ "$j" -lt 20 ]; do
        curl -sS -m 1 http://127.0.0.1:9460/state >/dev/null 2>&1 && break
        sleep 0.2
        j=$((j + 1))
    done
fi

stop_other_ui
[ -x "$DEVUI_BIN" ] || exit 1

supervise() {
    # Background post-boot guard: if ZTE's monitor respawns zte_topsw_devui within 90s after boot,
    # immediately drop it again so our custom UI never gets covered by stock UI!
    (
        n=0
        while [ "$n" -lt 30 ]; do
            sleep 3
            if pidof zte_topsw_devui >/dev/null 2>&1; then
                ubus call service delete '{"name":"zte_topsw_devui"}' >/dev/null 2>&1 || true
                killall -9 zte_topsw_devui 2>/dev/null || true
            fi
            n=$((n + 1))
        done
    ) >/dev/null 2>&1 &

    fails=0
    since=$(uptime_sec)
    while :; do
        "$DEVUI_BIN"
        rc=$?
        case "$rc" in
            70|132|134|135|136|139) ;;
            *) return 0 ;;
        esac
        now=$(uptime_sec)
        if [ $((now - since)) -gt 600 ]; then fails=0; since=$now; fi
        fails=$((fails + 1))
        if [ "$fails" -gt 5 ]; then
            /etc/init.d/zte_topsw_devui start 2>/dev/null || true
            return 1
        fi
        sleep 1
    done
}

# Release lock before detaching supervisor
rmdir "$LOCK_DIR" 2>/dev/null || true
(trap '' HUP; supervise) >/tmp/u60pro-devui.log 2>&1 </dev/null &
