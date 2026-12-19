#!/bin/sh
# Optional Wi-Fi Uplink Repeater for U60 Pro (MU5250 B28)
# Never modifies stock UCI wireless/network configs; cleanly restores AP on disconnect.
set -eu
PATH="/usr/sbin:/usr/bin:/sbin:/bin:$PATH"; export PATH

ROOT="/data/plugins/wifi-relay"
PROFILES="$ROOT/profiles"
RUN="/tmp/u60-relay"
CTRL="/data/vendor/wifi/hostapd"
TABLE=39933
PREF=19933
SRC_PREF=19934
LOCAL_PREF=19935
LOCKDIR="$RUN/.lock"

mkdir -p "$ROOT" "$PROFILES" "$RUN"
chmod 700 "$ROOT" "$PROFILES" "$RUN"

LAN_IP=$(uci -q get network.lan.ipaddr 2>/dev/null || echo 192.168.0.1)
LAN_NET=$(printf '%s\n' "$LAN_IP" | awk -F. 'NF==4{printf "%s.%s.%s.0", $1,$2,$3}')

acquire_lock() {
    i=0
    while ! mkdir "$LOCKDIR" 2>/dev/null; do
        i=$((i + 1))
        [ "$i" -lt 25 ] || { rm -rf "$LOCKDIR"; mkdir "$LOCKDIR" 2>/dev/null || true; break; }
        sleep 1
    done
    trap 'rm -rf "$LOCKDIR"' EXIT
}

remove_rules() {
    ip rule del pref "$PREF" iif br-lan lookup "$TABLE" 2>/dev/null || true
    ip rule del pref "$LOCAL_PREF" iif lo lookup "$TABLE" 2>/dev/null || true
    if [ -f "$RUN/source-ip" ]; then
        src=$(cat "$RUN/source-ip" 2>/dev/null || true)
        [ -n "$src" ] && ip rule del pref "$SRC_PREF" from "$src/32" lookup "$TABLE" 2>/dev/null || true
    fi
    if [ -f "$RUN/interface" ]; then
        old_if=$(cat "$RUN/interface" 2>/dev/null || true)
        [ -n "$old_if" ] && ip route del default dev "$old_if" metric 64 2>/dev/null || true
    fi
    ip route del default dev wlan2 metric 64 2>/dev/null || true
    ip route del default dev wlan0 metric 64 2>/dev/null || true
    ip route flush table "$TABLE" 2>/dev/null || true

    for spec in 'filter FORWARD U60R_FWD' 'filter INPUT U60R_IN' 'nat PREROUTING U60R_DNS' 'nat POSTROUTING U60R_NAT'; do
        set -- $spec
        while iptables -w 2 -t "$1" -C "$2" -j "$3" 2>/dev/null; do
            iptables -w 2 -t "$1" -D "$2" -j "$3" || break
        done
        iptables -w 2 -t "$1" -F "$3" 2>/dev/null || true
        iptables -w 2 -t "$1" -X "$3" 2>/dev/null || true
    done
    while ip6tables -w 2 -C FORWARD -j U60R_V6 2>/dev/null; do
        ip6tables -w 2 -D FORWARD -j U60R_V6 || break
    done
    ip6tables -w 2 -F U60R_V6 2>/dev/null || true
    ip6tables -w 2 -X U60R_V6 2>/dev/null || true
    rm -f "$RUN/rules-owned" "$RUN/source-ip"
}

kill_pidfile() {
    [ -s "$1" ] || return 0
    pid=$(cat "$1" 2>/dev/null || true)
    case "$pid" in ''|*[!0-9]*) rm -f "$1"; return 0 ;; esac
    kill -TERM "$pid" 2>/dev/null || true
    n=0
    while kill -0 "$pid" 2>/dev/null && [ "$n" -lt 5 ]; do sleep 1; n=$((n + 1)); done
    kill -KILL "$pid" 2>/dev/null || true
    rm -f "$1"
}

restore_ap() {
    remove_rules
    kill_pidfile "$RUN/dhcp.pid"
    kill_pidfile "$RUN/wpa.pid"

    for cand in wlan2 wlan0; do
        [ -e "/sys/class/net/$cand" ] || continue
        need=0
        if [ -f "$RUN/interface" ] && [ "$(cat "$RUN/interface" 2>/dev/null || true)" = "$cand" ]; then need=1; fi
        iw dev "$cand" info 2>/dev/null | grep -q 'type managed' && need=1
        [ "$need" = 1 ] || continue

        ip link set "$cand" down 2>/dev/null || true
        iw dev "$cand" set type __ap 2>/dev/null || true
        ip -4 addr flush dev "$cand" 2>/dev/null || true
        if [ -f "$RUN/old-addrs-$cand" ]; then
            while IFS= read -r addr; do
                [ -n "$addr" ] && ip addr add "$addr" dev "$cand" 2>/dev/null || true
            done < "$RUN/old-addrs-$cand"
        fi
        ip link set "$cand" master br-lan 2>/dev/null || true
        ip link set "$cand" up 2>/dev/null || true
        hostapd_cli -p "$CTRL" -i "$cand" disable >/dev/null 2>&1 || true
        hostapd_cli -p "$CTRL" -i "$cand" enable >/dev/null 2>&1 || true
        n=0
        while ! hostapd_cli -p "$CTRL" -i "$cand" status 2>/dev/null | grep -q '^state=ENABLED' && [ "$n" -lt 6 ]; do
            hostapd_cli -p "$CTRL" -i "$cand" enable >/dev/null 2>&1 || true
            sleep 1
            n=$((n + 1))
        done
    done
    rm -f "$RUN/interface" "$RUN/ssid" "$RUN/band" "$RUN/lease" "$RUN/wpa.conf" "$RUN/connected" "$RUN/link.state" "$RUN/lost_count"
    # Keep Mihomo outbound sockets cleanly synced back to 5G rmnet_data0 if VPN is running
    if [ -s /var/run/u60pro-mihomo.pid ] && kill -0 "$(cat /var/run/u60pro-mihomo.pid 2>/dev/null)" 2>/dev/null; then
        cur_m=$(cat /data/plugins/mihomo/current_mode 2>/dev/null || echo residential)
        sh /data/plugins/mihomo/ctl.sh start "$cur_m" >/dev/null 2>&1 || sh /data/plugins/mihomo/forwarding.sh sync >/dev/null 2>&1 || true
    fi
}

scan_json() {
    scan_if="wlan2"
    if [ -f "$RUN/interface" ] && [ "$(cat "$RUN/interface" 2>/dev/null || true)" = "wlan2" ]; then
        scan_if="wlan0"
    fi
    iw dev "$scan_if" scan 2>/dev/null | awk '
    function flush() {
        if (ssid == "" || ssid ~ /^\\x00/) return
        band = (freq >= 5000 ? 5 : 2)
        key = band "|" ssid
        if (!(key in best) || sig > best[key]) {
            best[key] = sig
            b_ssid[key] = ssid
            b_band[key] = band
            b_freq[key] = freq
            b_sec[key] = sec
        }
    }
    /^BSS / { flush(); ssid=""; freq=0; sig=-100; sec="OPEN"; next }
    /^\tfreq:/ { freq = int($2); next }
    /^\tsignal:/ { sig = int($2); next }
    /^\tSSID:/ {
        s = $0
        sub(/^\tSSID:[ \t]*/, "", s)
        gsub(/\\/, "\\\\", s)
        gsub(/"/, "\\\"", s)
        ssid = s
        next
    }
    /RSN:|WPA:/ { sec = "WPA"; next }
    END {
        flush()
        printf "["
        first = 1
        for (k in best) {
            if (!first) printf ","
            first = 0
            printf "{\"ssid\":\"%s\",\"band\":%d,\"freq\":%d,\"signal\":%d,\"sec\":\"%s\"}", b_ssid[k], b_band[k], b_freq[k], best[k], b_sec[k]
        }
        printf "]\n"
    }
    '
}

save_profile() {
    band="$1"; ssid="$2"; psk="$3"
    key=$(printf '%s' "${band}_${ssid}" | sha256sum | cut -c1-16)
    tmp="$PROFILES/$key.prof.tmp"
    printf '%s\n%s\n%s\n' "$band" "$ssid" "$psk" > "$tmp"
    chmod 600 "$tmp"
    mv -f "$tmp" "$PROFILES/$key.prof"
}

connect_wifi() {
    band="${1:-5}"
    ssid="${2:-}"
    psk="${3:-}"
    [ -n "$ssid" ] || { echo "SSID 不能为空" >&2; exit 1; }
    case "$band" in 2|5) ;; *) band=5 ;; esac
    IF="wlan2"; OTHER="wlan0"
    [ "$band" = "5" ] || { IF="wlan0"; OTHER="wlan2"; }

    # Pre-clean any existing relay session first
    restore_ap

    # Safety preflight
    [ "$(uci -q get wireless.zte_mbb.mesh_onoff 2>/dev/null || echo 0)" = "0" ] || { echo "请先关闭 Mesh 功能" >&2; exit 1; }
    [ "$(uci -q get wireless.zte_mbb.mlo 2>/dev/null || echo 0)" = "0" ] || { echo "请先关闭 MLO 双频合一" >&2; exit 1; }
    iw dev "$OTHER" info 2>/dev/null | grep -q 'type AP' || { echo "备用 AP 频段 ($OTHER) 未运行，拒绝接管 $IF" >&2; exit 1; }
    hostapd_cli -p "$CTRL" -i "$IF" ping 2>/dev/null | grep -q '^PONG$' || { echo "$IF hostapd 未就绪" >&2; exit 1; }

    # Prevent ZTE band-steering (zte_wifi_bs.sh) from kicking 2.4G clients toward a disabled 5G AP
    if [ "$(uci -q get wireless.zte_mbb.lbd 2>/dev/null || echo 0)" != "0" ]; then
        uci set wireless.zte_mbb.lbd='0' 2>/dev/null && uci commit wireless 2>/dev/null || true
    fi
    for bspid in $(ps w 2>/dev/null | awk '/zte_wifi_bs\.sh/ && !/awk/ {print $1}'); do
        kill "$bspid" 2>/dev/null || true
    done
    rm -f /tmp/zte_wifi_bs_started 2>/dev/null || true

    # Save current addresses & switch IF from AP to managed STA
    ip -o -4 addr show dev "$IF" | awk '{print $4}' > "$RUN/old-addrs-$IF"
    printf '%s\n' "$IF" > "$RUN/interface"
    printf '%s\n' "$band" > "$RUN/band"
    printf '%s\n' "$ssid" > "$RUN/ssid"

    if ! hostapd_cli -p "$CTRL" -i "$IF" disable 2>/dev/null | grep -q '^OK$'; then
        restore_ap; echo "无法暂停 $IF AP" >&2; exit 1
    fi
    ip link set "$IF" nomaster 2>/dev/null || true
    ip link set "$IF" down
    iw dev "$IF" set type managed
    ip -4 addr flush dev "$IF" 2>/dev/null || true
    ip link set "$IF" up

    # Generate wpa_supplicant config
    mkdir -p "$RUN/wpa-ctrl"
    cat > "$RUN/wpa.conf" <<WPA_HEAD
ctrl_interface=$RUN/wpa-ctrl
update_config=0
country=CN
network={
    ssid="$ssid"
    scan_ssid=1
WPA_HEAD
    if [ -z "$psk" ]; then
        printf '    key_mgmt=NONE\n}\n' >> "$RUN/wpa.conf"
    else
        printf '    psk="%s"\n    key_mgmt=WPA-PSK SAE\n    ieee80211w=1\n}\n' "$psk" >> "$RUN/wpa.conf"
    fi
    chmod 600 "$RUN/wpa.conf"
    rm -f "$RUN/wpa.log" "$RUN/lease"

    wpa_supplicant -B -D nl80211 -i "$IF" -c "$RUN/wpa.conf" -P "$RUN/wpa.pid" -f "$RUN/wpa.log"

    # Wait up to 25s for association
    n=0
    while ! wpa_cli -p "$RUN/wpa-ctrl" -i "$IF" status 2>/dev/null | grep -q '^wpa_state=COMPLETED$'; do
        if grep -qiE 'WRONG_KEY|pre-shared key may be incorrect' "$RUN/wpa.log" 2>/dev/null; then
            restore_ap; echo "Wi-Fi 密码错误" >&2; exit 1
        fi
        n=$((n + 1))
        if [ "$n" -ge 25 ]; then
            restore_ap; echo "连接上游 Wi-Fi 超时（请确认频段与密码）" >&2; exit 1
        fi
        sleep 1
    done

    # Allow DHCP replies before running udhcpc
    iptables -w 2 -N U60R_IN 2>/dev/null || iptables -w 2 -F U60R_IN
    iptables -w 2 -A U60R_IN -i "$IF" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    iptables -w 2 -A U60R_IN -i "$IF" -p udp --sport 67 --dport 68 -j ACCEPT
    iptables -w 2 -A U60R_IN -i "$IF" -j DROP
    iptables -w 2 -C INPUT -j U60R_IN 2>/dev/null || iptables -w 2 -I INPUT 1 -j U60R_IN

    # Run udhcpc in background so renewals keep working
    nohup udhcpc -f -i "$IF" -s "$ROOT/dhcp-hook.sh" -p "$RUN/dhcp.pid" -t 6 -T 2 -n > "$RUN/dhcp.log" 2>&1 </dev/null &
    n=0
    while [ ! -s "$RUN/lease" ]; do
        n=$((n + 1))
        if [ "$n" -ge 20 ]; then
            restore_ap; echo "上游 Wi-Fi 获取 IP（DHCP）超时" >&2; exit 1
        fi
        sleep 1
    done

    src=$(sed -n '1p' "$RUN/lease")
    prefix=$(sed -n '2p' "$RUN/lease")
    gw=$(sed -n '3p' "$RUN/lease")
    dns1=$(sed -n '4p' "$RUN/lease")

    # Subnet conflict guard against LAN (192.168.0.x)
    case "$src" in
        192.168.0.*)
            restore_ap; echo "上游 Wi-Fi 网段 ($src) 与本机局域网 (192.168.0.1) 冲突，已自动恢复原状" >&2; exit 1
            ;;
    esac

    ip addr replace "$src/$prefix" dev "$IF"
    printf '%s\n' "$src" > "$RUN/source-ip"
    : > "$RUN/rules-owned"

    # Routing: isolated table 39933 + metric 64 default in main (beats 5G SIM metric 256 so Mihomo auto-detects upstream Wi-Fi!)
    ip route replace "$LAN_NET/24" dev br-lan table "$TABLE"
    ip route replace default via "$gw" dev "$IF" onlink table "$TABLE"
    ip route replace default via "$gw" dev "$IF" metric 64
    ip rule add pref "$PREF" iif br-lan lookup "$TABLE"
    ip rule add pref "$SRC_PREF" from "$src/32" lookup "$TABLE"
    ip rule add pref "$LOCAL_PREF" iif lo lookup "$TABLE"

    # Firewall forwarding + NAT (NAT all traffic leaving $IF, including Mihomo local proxy sockets)
    iptables -w 2 -N U60R_FWD 2>/dev/null || iptables -w 2 -F U60R_FWD
    iptables -w 2 -A U60R_FWD -i br-lan -o "$IF" -j ACCEPT
    iptables -w 2 -A U60R_FWD -i "$IF" -o br-lan -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    iptables -w 2 -A U60R_FWD -i "$IF" -j DROP
    iptables -w 2 -C FORWARD -j U60R_FWD 2>/dev/null || iptables -w 2 -I FORWARD 1 -j U60R_FWD

    iptables -w 2 -t nat -N U60R_NAT 2>/dev/null || iptables -w 2 -t nat -F U60R_NAT
    iptables -w 2 -t nat -A U60R_NAT -o "$IF" -j MASQUERADE
    iptables -w 2 -t nat -C POSTROUTING -j U60R_NAT 2>/dev/null || iptables -w 2 -t nat -I POSTROUTING 1 -j U60R_NAT

    iptables -w 2 -t nat -N U60R_DNS 2>/dev/null || iptables -w 2 -t nat -F U60R_DNS
    for proto in udp tcp; do
        iptables -w 2 -t nat -A U60R_DNS -i br-lan -d "$LAN_IP" -p "$proto" --dport 53 -j DNAT --to-destination "$dns1"
    done
    iptables -w 2 -t nat -C PREROUTING -j U60R_DNS 2>/dev/null || iptables -w 2 -t nat -I PREROUTING 1 -j U60R_DNS

    ip6tables -w 2 -N U60R_V6 2>/dev/null || ip6tables -w 2 -F U60R_V6
    ip6tables -w 2 -A U60R_V6 -i br-lan ! -o br-lan -j REJECT
    ip6tables -w 2 -C FORWARD -j U60R_V6 2>/dev/null || ip6tables -w 2 -I FORWARD 1 -j U60R_V6

    : > "$RUN/connected"
    save_profile "$band" "$ssid" "$psk"

    # If Mihomo is running, re-sync forwarding so Mihomo DNS (:53 -> :1053) sits above U60R_DNS
    # and reload active Mihomo mode cleanly so outbound sockets pick up the new metric-64 Wi-Fi route immediately!
    if [ -s /var/run/u60pro-mihomo.pid ] && kill -0 "$(cat /var/run/u60pro-mihomo.pid 2>/dev/null)" 2>/dev/null; then
        cur_m=$(cat /data/plugins/mihomo/current_mode 2>/dev/null || echo residential)
        sh /data/plugins/mihomo/ctl.sh start "$cur_m" >/dev/null 2>&1 || sh /data/plugins/mihomo/forwarding.sh sync >/dev/null 2>&1 || true
    fi
    echo "connected:$ssid:$src"
}

connect_saved() {
    id="${1:-}"
    f="$PROFILES/$id.prof"
    [ -f "$f" ] || { echo "未找到已保存的 Wi-Fi 配置" >&2; exit 1; }
    b=$(sed -n '1p' "$f")
    s=$(sed -n '2p' "$f")
    p=$(sed -n '3p' "$f")
    connect_wifi "$b" "$s" "$p"
}

status_json() {
    conn="false"
    active="false"
    wstate="OFF"
    band=""
    ifname=""
    ssid=""
    ip=""
    gw=""
    dns=""
    sig="0"
    if [ -f "$RUN/connected" ] || [ -f "$RUN/rules-owned" ] || [ -s "$RUN/wpa.pid" ]; then
        active="true"
    fi
    if [ -f "$RUN/interface" ]; then
        ifname=$(cat "$RUN/interface" 2>/dev/null || true)
        [ -n "$ifname" ] && iw dev "$ifname" info 2>/dev/null | grep -q 'type managed' && active="true"
    fi
    if [ "$active" = "true" ]; then
        band=$(cat "$RUN/band" 2>/dev/null || echo 5)
        ssid=$(cat "$RUN/ssid" 2>/dev/null | sed 's/\\/\\\\/g; s/"/\\"/g')
        ip=$(sed -n '1p' "$RUN/lease" 2>/dev/null || true)
        gw=$(sed -n '3p' "$RUN/lease" 2>/dev/null || true)
        dns=$(sed -n '4p' "$RUN/lease" 2>/dev/null || true)
        if [ -n "$ifname" ]; then
            wstate=$(wpa_cli -p "$RUN/wpa-ctrl" -i "$ifname" status 2>/dev/null | awk -F= '/^wpa_state=/{print $2; exit}')
            [ -n "$wstate" ] || wstate="DISCONNECTED"
            if [ "$wstate" = "COMPLETED" ]; then
                conn="true"
                sig=$(iw dev "$ifname" link 2>/dev/null | awk '/signal:/ {print int($2); exit}')
                [ -n "$sig" ] || sig="0"
            fi
        fi
    fi
    # Build saved profiles JSON array
    saved="["
    first=1
    for pf in "$PROFILES"/*.prof; do
        [ -f "$pf" ] || continue
        pid=$(basename "$pf" .prof)
        pb=$(sed -n '1p' "$pf" 2>/dev/null || echo 5)
        ps=$(sed -n '2p' "$pf" 2>/dev/null | sed 's/\\/\\\\/g; s/"/\\"/g')
        [ -n "$ps" ] || continue
        [ "$first" = 1 ] || saved="$saved,"
        first=0
        saved="${saved}{\"id\":\"${pid}\",\"band\":${pb},\"ssid\":\"${ps}\"}"
    done
    saved="${saved}]"
    printf '{"connected":%s,"active":%s,"wpa_state":"%s","band":"%s","ifname":"%s","ssid":"%s","ip":"%s","gw":"%s","dns":"%s","signal":%s,"saved":%s}\n' \
        "$conn" "$active" "$wstate" "$band" "$ifname" "$ssid" "$ip" "$gw" "$dns" "$sig" "$saved"
}

case "${1:-status}" in
    status) status_json ;;
    scan) scan_json ;;
    connect)
        acquire_lock
        connect_wifi "${2:-5}" "${3:-}" "${4:-}"
        ;;
    connect_saved)
        acquire_lock
        connect_saved "${2:-}"
        ;;
    delete_saved)
        acquire_lock
        rm -f "$PROFILES/${2:-}.prof"
        echo "deleted"
        ;;
    disconnect|stop)
        acquire_lock
        restore_ap
        echo "disconnected"
        ;;
    *)
        echo "Usage: $0 {status|scan|connect <2|5> <ssid> [psk]|connect_saved <id>|delete_saved <id>|disconnect}" >&2
        exit 2
        ;;
esac
