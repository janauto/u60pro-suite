#!/bin/sh
# U60 Pro SIM Asset, Monthly Quota, Balance & Billing Auto-Sync + Wi-Fi Relay RF Telemetry
# - Tracks cellular SIM bytes on rmnet_data0 (excludes Wi-Fi Relay traffic)
# - Tracks Wi-Fi Relay RF telemetry (RSSI, quality, TX/RX bitrate, channel, width, txpower, gateway) -> /tmp/u60-relay/link.state
# - Tracks SIM phone number (auto MSISDN or per-ICCID saved), carrier, balance (元), monthly fee, billing day & next-billing countdown
# - Passive SMS parser auto-updates traffic AND balance AND auto-detects billing day from 10099/10086/10010/10001 SMS
set -u

BASE="/data/plugins/quota"
CONF="$BASE/quota.conf"
STATE="$BASE/state.env"
TMP_STATE="/tmp/u60-quota.state"
RELAY_LINK="/tmp/u60-relay/link.state"
PIDFILE="/var/run/u60-quota.pid"
mkdir -p "$BASE"

calc_cycle_key() {
    rday="${1:-1}"
    y=$(date +%Y)
    m=$(date +%m | sed 's/^0//')
    d=$(date +%d | sed 's/^0//')
    if [ "$d" -lt "$rday" ]; then
        m=$((m - 1))
        if [ "$m" -le 0 ]; then
            m=12
            y=$((y - 1))
        fi
    fi
    printf '%04d-%02d' "$y" "$m"
}

calc_next_bill() {
    rday="${1:-1}"
    y=$(date +%Y)
    m=$(date +%m | sed 's/^0//')
    d=$(date +%d | sed 's/^0//')
    awk -v y="$y" -v m="$m" -v d="$d" -v r="$rday" '
    function mdays(yr, mo) {
        if (mo==2) return ((yr%4==0 && yr%100!=0) || yr%400==0) ? 29 : 28;
        if (mo==4 || mo==6 || mo==9 || mo==11) return 30;
        return 31;
    }
    BEGIN {
        if (d < r) {
            ny = y; nm = m;
            days = r - d;
        } else if (d == r) {
            ny = y; nm = m;
            days = 0;
        } else {
            nm = m + 1; ny = y;
            if (nm > 12) { nm = 1; ny = y + 1; }
            days = (mdays(y, m) - d) + r;
        }
        printf "%d %d月%d日\n", days, nm, r;
    }'
}

init_defaults() {
    [ -f "$CONF" ] || cat > "$CONF" <<'EOF'
LIMIT_GB=200
RESET_DAY=1
WARN_PCT=80
AUTO_CUTOFF=1
SIM_PHONE=
BALANCE_YUAN=
MONTHLY_FEE=0
AUTO_SYNC=1
SMS_NUM=
SMS_CMD=
EOF
    if [ ! -f "$STATE" ]; then
        cat > "$STATE" <<EOF
CYCLE_KEY=$(calc_cycle_key 1)
SIM_USED_BYTES=0
RELAY_SAVED_BYTES=0
LAST_SIM_RAW=0
LAST_RELAY_RAW=0
LAST_SAVE_TS=0
LAST_SMS_ID=0
LAST_AUTO_SYNC_DAY=
LAST_SYNC_NOTE='未同步'
CUTOFF_ACTIVE=0
CUTOFF_OVERRIDE_CYC=
NOTIFIED_WARN_CYC=
NOTIFIED_CRIT_CYC=
NOTIFIED_CUT_CYC=
LAST_ALERT=
EOF
    fi
}

read_if_bytes() {
    ifn="$1"
    awk -v dev="${ifn}:" '$1 == dev { printf "%.0f\n", $2 + $10; found=1; exit } END { if (!found) print 0 }' /proc/net/dev 2>/dev/null || echo 0
}

load_all() {
    init_defaults
    LIMIT_GB=200; RESET_DAY=1; WARN_PCT=80; AUTO_CUTOFF=1; SIM_PHONE=""; BALANCE_YUAN=""; MONTHLY_FEE=0; AUTO_SYNC=1; SMS_NUM=""; SMS_CMD=""
    # shellcheck disable=SC1090
    . "$CONF" 2>/dev/null || true
    CYCLE_KEY=""; SIM_USED_BYTES=0; RELAY_SAVED_BYTES=0; LAST_SIM_RAW=0; LAST_RELAY_RAW=0; LAST_SAVE_TS=0; LAST_SMS_ID=0; LAST_AUTO_SYNC_DAY=""; LAST_SYNC_NOTE="未同步"
    CUTOFF_ACTIVE=0; CUTOFF_OVERRIDE_CYC=""; NOTIFIED_WARN_CYC=""; NOTIFIED_CRIT_CYC=""; NOTIFIED_CUT_CYC=""; LAST_ALERT=""
    # shellcheck disable=SC1090
    . "$STATE" 2>/dev/null || true
}

save_conf() {
    cat > "$CONF.tmp" <<EOF
LIMIT_GB=$LIMIT_GB
RESET_DAY=$RESET_DAY
WARN_PCT=$WARN_PCT
AUTO_CUTOFF=$AUTO_CUTOFF
SIM_PHONE='$SIM_PHONE'
BALANCE_YUAN='$BALANCE_YUAN'
MONTHLY_FEE=$MONTHLY_FEE
AUTO_SYNC=$AUTO_SYNC
SMS_NUM='$SMS_NUM'
SMS_CMD='$SMS_CMD'
EOF
    mv -f "$CONF.tmp" "$CONF"
}

save_state() {
    now_ts=$(date +%s)
    cat > "$STATE.tmp" <<EOF
CYCLE_KEY=$CYCLE_KEY
SIM_USED_BYTES=$SIM_USED_BYTES
RELAY_SAVED_BYTES=$RELAY_SAVED_BYTES
LAST_SIM_RAW=$LAST_SIM_RAW
LAST_RELAY_RAW=$LAST_RELAY_RAW
LAST_SAVE_TS=$now_ts
LAST_SMS_ID=$LAST_SMS_ID
LAST_AUTO_SYNC_DAY='$LAST_AUTO_SYNC_DAY'
LAST_SYNC_NOTE='$LAST_SYNC_NOTE'
CUTOFF_ACTIVE=${CUTOFF_ACTIVE:-0}
CUTOFF_OVERRIDE_CYC='$CUTOFF_OVERRIDE_CYC'
NOTIFIED_WARN_CYC='$NOTIFIED_WARN_CYC'
NOTIFIED_CRIT_CYC='$NOTIFIED_CRIT_CYC'
NOTIFIED_CUT_CYC='$NOTIFIED_CUT_CYC'
LAST_ALERT='$LAST_ALERT'
EOF
    mv -f "$STATE.tmp" "$STATE"
    LAST_SAVE_TS=$now_ts
}

# Safe cellular-only firewall cutoff (ONLY drops rmnet_data+; Wi-Fi Relay, SMS, LAN, SSH & WebUI stay 100% online)
apply_cutoff_fw() {
    for ipt in iptables ip6tables; do
        command -v "$ipt" >/dev/null 2>&1 || continue
        "$ipt" -N U60Q_CUTOFF 2>/dev/null || true
        "$ipt" -F U60Q_CUTOFF 2>/dev/null || true
        "$ipt" -A U60Q_CUTOFF -o rmnet_data+ -j DROP 2>/dev/null || true
        "$ipt" -A U60Q_CUTOFF -i rmnet_data+ -j DROP 2>/dev/null || true
        "$ipt" -C FORWARD -j U60Q_CUTOFF 2>/dev/null || "$ipt" -I FORWARD 1 -j U60Q_CUTOFF 2>/dev/null || true
        "$ipt" -C OUTPUT  -j U60Q_CUTOFF 2>/dev/null || "$ipt" -I OUTPUT  1 -j U60Q_CUTOFF 2>/dev/null || true
    done
}

clear_cutoff_fw() {
    for ipt in iptables ip6tables; do
        command -v "$ipt" >/dev/null 2>&1 || continue
        while "$ipt" -D FORWARD -j U60Q_CUTOFF 2>/dev/null; do :; done
        while "$ipt" -D OUTPUT  -j U60Q_CUTOFF 2>/dev/null; do :; done
        "$ipt" -F U60Q_CUTOFF 2>/dev/null || true
        "$ipt" -X U60Q_CUTOFF 2>/dev/null || true
    done
}

sync_cutoff_fw() {
    if [ "${CUTOFF_ACTIVE:-0}" = "1" ]; then
        apply_cutoff_fw
    else
        clear_cutoff_fw
    fi
}

send_quota_push() {
    ptitle="$1"; pbody="$2"
    if [ -x /data/plugins/sms-forwarder/forwarder.sh ] || [ -f /data/plugins/sms-forwarder/forwarder.sh ]; then
        sh /data/plugins/sms-forwarder/forwarder.sh push "$ptitle" "$pbody" >/dev/null 2>&1 || true
    fi
}

# Evaluate thresholds, dispatch one-shot cycle alerts, and enforce auto-cutoff when exhausted
check_alerts_and_cutoff() {
    eval "$(awk -v lim="$LIMIT_GB" -v used="$SIM_USED_BYTES" -v warn="$WARN_PCT" '
    BEGIN {
        gb = 1073741824.0;
        if (lim < 1) lim = 100;
        u = used / gb;
        rem = lim - u;
        if (rem < 0) rem = 0;
        pct = int((u * 100.0) / lim + 0.5);
        if (pct > 100) pct = 100;
        if (pct < 0) pct = 0;
        exhausted = (used >= lim * gb) ? 1 : 0;
        crit = (exhausted || pct >= 95 || (rem <= 5.0 && lim >= 20)) ? 1 : 0;
        warned = (pct >= warn) ? 1 : 0;
        printf "Q_PCT=%d Q_U=%.2f Q_REM=%.2f Q_EXH=%d Q_CRIT=%d Q_WARN=%d\n", pct, u, rem, exhausted, crit, warned;
    }')"

    changed=0
    if [ "$Q_EXH" = "1" ]; then
        if [ "$NOTIFIED_CUT_CYC" != "$CYCLE_KEY" ]; then
            NOTIFIED_CUT_CYC="$CYCLE_KEY"
            if [ "$AUTO_CUTOFF" = "1" ] && [ "$CUTOFF_OVERRIDE_CYC" != "$CYCLE_KEY" ]; then
                LAST_ALERT="$(date '+%m-%d %H:%M') 流量已耗尽并自动断流"
                send_quota_push "U60 Pro 流量耗尽已断流" "本月蜂窝通用流量已用尽 (${Q_U}/${LIMIT_GB}GB)，已自动掐断蜂窝上网（Wi-Fi中继与短信正常，可随时手动恢复）。"
            else
                LAST_ALERT="$(date '+%m-%d %H:%M') 套餐流量已用尽(100%)"
                send_quota_push "U60 Pro 流量已用尽" "本月蜂窝通用流量已达上限 (${Q_U}/${LIMIT_GB}GB)，请注意套餐超额扣费。"
            fi
            changed=1
        fi
        if [ "$AUTO_CUTOFF" = "1" ] && [ "$CUTOFF_OVERRIDE_CYC" != "$CYCLE_KEY" ] && [ "${CUTOFF_ACTIVE:-0}" != "1" ]; then
            CUTOFF_ACTIVE=1
            apply_cutoff_fw
            changed=1
        fi
    elif [ "$Q_CRIT" = "1" ]; then
        if [ "$NOTIFIED_CRIT_CYC" != "$CYCLE_KEY" ]; then
            NOTIFIED_CRIT_CYC="$CYCLE_KEY"
            LAST_ALERT="$(date '+%m-%d %H:%M') 流量告急 剩${Q_REM}GB"
            send_quota_push "U60 Pro 流量告急 (${Q_PCT}%)" "本月蜂窝流量已用 ${Q_U}GB，仅剩 ${Q_REM}GB（套餐 ${LIMIT_GB}GB）。"
            changed=1
        fi
    elif [ "$Q_WARN" = "1" ]; then
        if [ "$NOTIFIED_WARN_CYC" != "$CYCLE_KEY" ]; then
            NOTIFIED_WARN_CYC="$CYCLE_KEY"
            LAST_ALERT="$(date '+%m-%d %H:%M') 达${WARN_PCT}%预警 剩${Q_REM}GB"
            send_quota_push "U60 Pro 流量预警 (${Q_PCT}%)" "已达设定阈值 ${WARN_PCT}%：本月已用 ${Q_U}GB，剩余 ${Q_REM}GB。"
            changed=1
        fi
    fi

    # Keep iptables synced with persisted CUTOFF_ACTIVE
    sync_cutoff_fw
    [ "$changed" = "1" ] && save_state
}

# Collect live Wi-Fi Relay RF telemetry into /tmp/u60-relay/link.state (for DevUI C + relay.html)
# Also auto-falls back to 5G cellular if upstream Wi-Fi link stays lost for ~30s (unless disabled).
update_relay_rf() {
    if [ ! -f /tmp/u60-relay/connected ] || [ ! -f /tmp/u60-relay/interface ]; then
        rm -f "$RELAY_LINK" /tmp/u60-relay/lost_count
        return 0
    fi
    rif=$(cat /tmp/u60-relay/interface 2>/dev/null || true)
    [ -n "$rif" ] || return 0
    link=$(iw dev "$rif" link 2>/dev/null || true)
    if ! wpa_cli -p /tmp/u60-relay/wpa-ctrl -i "$rif" status 2>/dev/null | grep -q '^wpa_state=COMPLETED$' || ! printf '%s\n' "$link" | grep -q '^Connected to'; then
        lc=$(cat /tmp/u60-relay/lost_count 2>/dev/null || echo 0)
        lc=$((lc + 1))
        echo "$lc" > /tmp/u60-relay/lost_count
        cat > "$RELAY_LINK.tmp" <<EOF
RSSI=-99
QUAL=已断联
PCT=0
RX_MBPS=0
TX_MBPS=0
CH=0
FREQ=0
WIDTH=-
TXPOWER=0
BSSID=-
IP=-
GW=-
BAND=$(cat /tmp/u60-relay/band 2>/dev/null || echo 5)
EOF
        mv -f "$RELAY_LINK.tmp" "$RELAY_LINK"
        if [ "$lc" -ge 3 ] && [ ! -f /data/plugins/wifi-relay/no_autofallback ] && [ ! -d /tmp/u60-relay/lock ]; then
            sh /data/plugins/wifi-relay/relay.sh disconnect >/dev/null 2>&1 &
        fi
        return 0
    fi
    rm -f /tmp/u60-relay/lost_count
    info=$(iw dev "$rif" info 2>/dev/null || true)
    rssi=$(printf '%s\n' "$link" | awk '/signal:/ {print int($2); exit}')
    [ -n "$rssi" ] || rssi=-75
    freq=$(printf '%s\n' "$link" | awk '/freq:/ {print int($2); exit}')
    rxrate=$(printf '%s\n' "$link" | awk '/rx bitrate:/ {printf "%.0f", $3; exit}')
    txrate=$(printf '%s\n' "$link" | awk '/tx bitrate:/ {printf "%.0f", $3; exit}')
    bssid=$(printf '%s\n' "$link" | awk '/Connected to/ {print $3; exit}')
    ch=$(printf '%s\n' "$info" | awk '/channel / {print $2; exit}')
    width=$(printf '%s\n' "$info" | awk -F'width: ' '/width:/ {split($2,a,","); print a[1]; exit}')
    txp=$(printf '%s\n' "$info" | awk '/txpower/ {printf "%.0f", $2; exit}')
    ip=$(cat /tmp/u60-relay/source-ip 2>/dev/null || sed -n '1p' /tmp/u60-relay/lease 2>/dev/null || echo "-")
    gw=$(sed -n '3p' /tmp/u60-relay/lease 2>/dev/null || echo "-")
    band=$(cat /tmp/u60-relay/band 2>/dev/null || echo "5")

    # Signal quality rating & percentage (0..100)
    qual="良好"; pct=75
    if [ "$rssi" -ge -55 ]; then qual="极好"; pct=100
    elif [ "$rssi" -ge -65 ]; then qual="良好"; pct=82
    elif [ "$rssi" -ge -74 ]; then qual="一般"; pct=58
    elif [ "$rssi" -ge -82 ]; then qual="较弱"; pct=32
    else qual="极弱"; pct=15; fi

    cat > "$RELAY_LINK.tmp" <<EOF
RSSI=$rssi
QUAL=$qual
PCT=$pct
RX_MBPS=${rxrate:-0}
TX_MBPS=${txrate:-0}
CH=${ch:-0}
FREQ=${freq:-0}
WIDTH=${width:-20 MHz}
TXPOWER=${txp:-0}
BSSID=${bssid:--}
IP=${ip:--}
GW=${gw:--}
BAND=${band:-5}
EOF
    mv -f "$RELAY_LINK.tmp" "$RELAY_LINK"
}

read_sim_meta() {
    json=$(curl -sS -m 2 http://127.0.0.1:9460/state 2>/dev/null || true)
    SIM_MSISDN=""; SIM_ICCID=""; SIM_SLOT="1"; SIM_OPER="移动网络"
    if [ -n "$json" ]; then
        printf '%s' "$json" > /tmp/_q_meta.json
        SIM_MSISDN=$(jsonfilter -i /tmp/_q_meta.json -e '@.sim.msisdn' 2>/dev/null || true)
        SIM_ICCID=$(jsonfilter -i /tmp/_q_meta.json -e '@.sim.iccid' 2>/dev/null || true)
        SIM_SLOT=$(jsonfilter -i /tmp/_q_meta.json -e '@.sim.current_slot' 2>/dev/null || echo 1)
        op=$(jsonfilter -i /tmp/_q_meta.json -e '@.net.operator' 2>/dev/null || true)
        case "$op" in
            *Broadnet*|*CBN*|*广电*) SIM_OPER="中国广电" ;;
            *Mobile*|*移动*)         SIM_OPER="中国移动" ;;
            *Unicom*|*联通*)         SIM_OPER="中国联通" ;;
            *Telecom*|*电信*)        SIM_OPER="中国电信" ;;
            "")                      SIM_OPER="移动网络" ;;
            *)                       SIM_OPER="$op" ;;
        esac
        rm -f /tmp/_q_meta.json
    fi
    if [ -n "$SIM_MSISDN" ]; then
        EFF_PHONE="$SIM_MSISDN"
    elif [ -n "$SIM_PHONE" ]; then
        EFF_PHONE="$SIM_PHONE"
    else
        EFF_PHONE="未写入(点网页设置)"
    fi
    ICCID_TAIL=$(printf '%s' "$SIM_ICCID" | tail -c 6)
    [ -n "$ICCID_TAIL" ] || ICCID_TAIL="----"
}

write_tmp_summary() {
    read_sim_meta
    nb=$(calc_next_bill "$RESET_DAY")
    nb_days=$(printf '%s' "$nb" | awk '{print $1}')
    nb_date=$(printf '%s' "$nb" | awk '{print $2}')
    bal_disp="${BALANCE_YUAN:-未同步}"
    [ -n "$BALANCE_YUAN" ] && bal_disp="¥${BALANCE_YUAN}"

    awk -v lim="$LIMIT_GB" -v rday="$RESET_DAY" -v warn="$WARN_PCT" \
        -v autocut="${AUTO_CUTOFF:-1}" -v cutact="${CUTOFF_ACTIVE:-0}" -v lalert="${LAST_ALERT:-无}" \
        -v used="$SIM_USED_BYTES" -v saved="$RELAY_SAVED_BYTES" -v cyc="$CYCLE_KEY" \
        -v note="$LAST_SYNC_NOTE" -v phone="$EFF_PHONE" -v oper="$SIM_OPER" \
        -v slot="$SIM_SLOT" -v iccid="$ICCID_TAIL" -v bal="$bal_disp" \
        -v balraw="${BALANCE_YUAN:-}" -v fee="$MONTHLY_FEE" -v autosync="$AUTO_SYNC" \
        -v nbd="$nb_days" -v nbdt="$nb_date" '
    BEGIN {
        gb = 1073741824.0;
        u = used / gb;
        s = saved / gb;
        if (lim < 1) lim = 100;
        rem = lim - u;
        if (rem < 0) rem = 0;
        pct = int((u * 100.0) / lim + 0.5);
        if (pct > 100) pct = 100;
        if (pct < 0) pct = 0;
        alvl = 0;
        if (cutact == 1 || used >= lim * gb) alvl = 3;
        else if (pct >= 95 || (rem <= 5.0 && lim >= 20)) alvl = 2;
        else if (pct >= warn) alvl = 1;
        printf "LIMIT_GB=%d\nRESET_DAY=%d\nWARN_PCT=%d\nAUTO_CUTOFF=%d\nCUTOFF_ACTIVE=%d\nALERT_LEVEL=%d\nLAST_ALERT=%s\nCYCLE_KEY=%s\nPCT=%d\nUSED_GB=%.2f\nREM_GB=%.2f\nSAVED_GB=%.2f\nSYNC_NOTE=%s\nSIM_PHONE=%s\nSIM_OPER=%s\nSIM_SLOT=%s\nICCID_TAIL=%s\nBALANCE_DISP=%s\nBALANCE_RAW=%s\nMONTHLY_FEE=%s\nAUTO_SYNC=%s\nNEXT_BILL_DAYS=%s\nNEXT_BILL_DATE=%s\n",
               lim, rday, warn, autocut, cutact, alvl, lalert, cyc, pct, u, rem, s, note, phone, oper, slot, iccid, bal, balraw, fee, autosync, nbd, nbdt;
    }' > "$TMP_STATE.tmp"
    mv -f "$TMP_STATE.tmp" "$TMP_STATE"
}

# Parse operator SMS for Used GB, Remaining GB, Balance (元), and Billing Day
parse_carrier_sms() {
    printf '%s' "$1" | awk '
    function to_gb(num, unit) {
        u = toupper(unit);
        if (u == "MB" || u == "M") return num / 1024.0;
        if (u == "KB" || u == "K") return num / 1048576.0;
        return num + 0.0;
    }
    BEGIN { used = -1; rem = -1; bal = -9999; bday = 0; }
    {
        s = $0;
        if (match(s, /(已使用|已用)[^0-9]{0,24}[0-9]+(\.[0-9]+)?[ ]*(GB|G|MB|M)/)) {
            seg = substr(s, RSTART, RLENGTH);
            if (match(seg, /[0-9]+(\.[0-9]+)?/)) {
                n = substr(seg, RSTART, RLENGTH);
                rest = substr(seg, RSTART + RLENGTH);
                sub(/^[ ]+/, "", rest);
                used = to_gb(n, rest);
            }
        }
        if (match(s, /(剩余|余量|还剩|可用)[^0-9]{0,24}[0-9]+(\.[0-9]+)?[ ]*(GB|G|MB|M)/)) {
            seg = substr(s, RSTART, RLENGTH);
            if (match(seg, /[0-9]+(\.[0-9]+)?/)) {
                n = substr(seg, RSTART, RLENGTH);
                rest = substr(seg, RSTART + RLENGTH);
                sub(/^[ ]+/, "", rest);
                rem = to_gb(n, rest);
            }
        }
        # Match 话费余额 / 账户余额 / 可用余额 / 当前余额 XX.XX 元
        if (match(s, /(话费余额|账户余额|可用余额|当前余额|余额为|余额)[^0-9\-]{0,12}-?[0-9]+(\.[0-9]+)?[ ]*元/)) {
            seg = substr(s, RSTART, RLENGTH);
            if (match(seg, /-?[0-9]+(\.[0-9]+)?/)) {
                bal = substr(seg, RSTART, RLENGTH) + 0.0;
            }
        }
        # Detect monthly billing day if SMS mentions 扣费 / 月租 / 账单日
        if (match(s, /(每月|账单日|扣费日)[^0-9]{0,6}[0-9]{1,2}[ ]*(日|号)/)) {
            seg = substr(s, RSTART, RLENGTH);
            if (match(seg, /[0-9]{1,2}/)) {
                bd = substr(seg, RSTART, RLENGTH) + 0;
                if (bd >= 1 && bd <= 28) bday = bd;
            }
        }
    }
    END { printf "USED=%.3f REM=%.3f BAL=%.2f BDAY=%d\n", used, rem, bal, bday; }'
}

apply_parsed_usage() {
    parsed="$1"
    src="$2"
    u_gb=$(printf '%s' "$parsed" | awk '{for(i=1;i<=NF;i++) if($i~/^USED=/) {sub(/^USED=/,"",$i); print $i}}')
    r_gb=$(printf '%s' "$parsed" | awk '{for(i=1;i<=NF;i++) if($i~/^REM=/)  {sub(/^REM=/,"",$i);  print $i}}')
    bal=$(printf '%s' "$parsed"  | awk '{for(i=1;i<=NF;i++) if($i~/^BAL=/)  {sub(/^BAL=/,"",$i);  print $i}}')
    bday=$(printf '%s' "$parsed" | awk '{for(i=1;i<=NF;i++) if($i~/^BDAY=/) {sub(/^BDAY=/,"",$i); print $i}}')

    has_u=$(awk -v v="$u_gb" 'BEGIN{print (v+0 >= 0) ? 1 : 0}')
    has_r=$(awk -v v="$r_gb" 'BEGIN{print (v+0 >= 0) ? 1 : 0}')
    has_b=$(awk -v v="$bal"  'BEGIN{print (v+0 > -9000) ? 1 : 0}')
    has_d=$(awk -v v="$bday" 'BEGIN{print (v+0 >= 1 && v+0 <= 28) ? 1 : 0}')
    [ "$has_u" = "1" ] || [ "$has_r" = "1" ] || [ "$has_b" = "1" ] || [ "$has_d" = "1" ] || return 1

    conf_dirty=0
    if [ "$has_u" = "1" ] && [ "$has_r" = "1" ]; then
        tot=$(awk -v u="$u_gb" -v r="$r_gb" 'BEGIN{printf "%d", int(u + r + 0.5)}')
        [ "$tot" -ge 1 ] && LIMIT_GB="$tot" && conf_dirty=1
        SIM_USED_BYTES=$(awk -v u="$u_gb" 'BEGIN{printf "%.0f", u * 1073741824.0}')
        LAST_SIM_RAW=$(read_if_bytes rmnet_data0)
    elif [ "$has_u" = "1" ]; then
        SIM_USED_BYTES=$(awk -v u="$u_gb" 'BEGIN{printf "%.0f", u * 1073741824.0}')
        LAST_SIM_RAW=$(read_if_bytes rmnet_data0)
    elif [ "$has_r" = "1" ]; then
        SIM_USED_BYTES=$(awk -v l="$LIMIT_GB" -v r="$r_gb" 'BEGIN{v=(l-r)*1073741824.0; if(v<0)v=0; printf "%.0f", v}')
        LAST_SIM_RAW=$(read_if_bytes rmnet_data0)
    fi

    if [ "$has_b" = "1" ]; then
        BALANCE_YUAN="$bal"
        conf_dirty=1
    fi
    if [ "$has_d" = "1" ]; then
        RESET_DAY="$bday"
        CYCLE_KEY=$(calc_cycle_key "$RESET_DAY")
        conf_dirty=1
    fi
    [ "$conf_dirty" = "1" ] && save_conf
    LAST_SYNC_NOTE="$(date '+%m-%d %H:%M') ${src}已同步"
    save_state
    write_tmp_summary
    return 0
}

# Passive check: auto-calibrate traffic + balance + billing day from operator SMS
passive_sms_check() {
    json=$(curl -sS -m 2 http://127.0.0.1:9460/state 2>/dev/null || true)
    [ -n "$json" ] || return 0
    printf '%s' "$json" > /tmp/_q_st.json
    max_seen="$LAST_SMS_ID"
    idx=0
    while [ $idx -lt 12 ]; do
        cid=$(jsonfilter -i /tmp/_q_st.json -e "@.sms.list[$idx].id" 2>/dev/null || true)
        [ -n "$cid" ] || break
        case "$cid" in *[!0-9]*) idx=$((idx + 1)); continue ;; esac
        if [ "$cid" -gt "$LAST_SMS_ID" ] 2>/dev/null; then
            [ "$cid" -gt "$max_seen" ] && max_seen="$cid"
            num=$(jsonfilter -i /tmp/_q_st.json -e "@.sms.list[$idx].num" 2>/dev/null || true)
            case "$num" in
                *10099*|*10086*|*10010*|*10001*)
                    tx=$(jsonfilter -i /tmp/_q_st.json -e "@.sms.list[$idx].text" 2>/dev/null || true)
                    parsed=$(parse_carrier_sms "$tx")
                    if apply_parsed_usage "$parsed" "$num"; then
                        LAST_SMS_ID="$max_seen"
                        save_state
                    fi
                    ;;
            esac
        fi
        idx=$((idx + 1))
    done
    if [ "$max_seen" -gt "$LAST_SMS_ID" ] 2>/dev/null; then
        LAST_SMS_ID="$max_seen"
    fi
    rm -f /tmp/_q_st.json
}

encode_ascii_ucs2() {
    printf '%s' "$1" | od -An -tu1 | awk '{for(i=1;i<=NF;i++) printf "%04X", $i}'
}

detect_carrier_cmds() {
    if [ -n "$SMS_NUM" ] && [ -n "$SMS_CMD" ]; then
        printf '%s %s %s %s\n' "$SMS_NUM" "$SMS_CMD" "" "自定义($SMS_NUM)"
        return
    fi
    mnc=$(curl -sS -m 2 http://127.0.0.1:9460/state 2>/dev/null | jsonfilter -e '@.net.mnc' 2>/dev/null || echo "")
    case "$mnc" in
        0|2|4|7|8)   echo "10086 CXLL CXYE 中国移动" ;;
        1|6|9)       echo "10010 CXLL CXYE 中国联通" ;;
        3|5|11)      echo "10001 108 102 中国电信" ;;
        15)          echo "10099 CXLL CXYE 中国广电" ;;
        *)           echo "10086 CXLL CXYE 运营商" ;;
    esac
}

send_one_sms() {
    snum="$1"; scmd="$2"
    [ -n "$scmd" ] || return 0
    hex=$(encode_ascii_ucs2 "$scmd")
    ts=$(date "+%y;%m;%d;%H;%M;%S;+8")
    ubus call zwrt_wms zte_libwms_send_sms \
        "{\"number\":\"$snum\",\"sms_time\":\"$ts\",\"message_body\":\"$hex\",\"id\":\"-1\",\"encode_type\":\"GSM7_default\"}" >/dev/null 2>&1
}

do_sync_carrier() {
    load_all
    set -- $(detect_carrier_cmds)
    num="$1"; cmd_ll="$2"; cmd_ye="${3:-}"; cname="${4:-运营商}"

    curl -sS -m 2 http://127.0.0.1:9460/state > /tmp/_q_s0.json 2>/dev/null || true
    bmax=$(jsonfilter -i /tmp/_q_s0.json -e '@.sms.list[@].id' 2>/dev/null | sort -n | tail -n 1)
    [ -n "$bmax" ] || bmax=0

    date +%s > /tmp/u60-quota-sync.ts
    send_one_sms "$num" "$cmd_ll" || { echo "发送流量查询短信失败"; rm -f /tmp/_q_s0.json; return 1; }
    if [ -n "$cmd_ye" ] && [ "$num" != "10099" ]; then
        sleep 2
        send_one_sms "$num" "$cmd_ye" || true
    fi

    got_any=0
    for w in 1 2 3 4 5 6 7 8; do
        sleep 2
        curl -sS -m 2 http://127.0.0.1:9460/state > /tmp/_q_s1.json 2>/dev/null || continue
        idx=0
        while [ $idx -lt 12 ]; do
            cid=$(jsonfilter -i /tmp/_q_s1.json -e "@.sms.list[$idx].id" 2>/dev/null || true)
            [ -n "$cid" ] || break
            case "$cid" in *[!0-9]*) idx=$((idx + 1)); continue ;; esac
            if [ "$cid" -gt "$bmax" ] 2>/dev/null; then
                rnum=$(jsonfilter -i /tmp/_q_s1.json -e "@.sms.list[$idx].num" 2>/dev/null || true)
                rtx=$(jsonfilter -i /tmp/_q_s1.json -e "@.sms.list[$idx].text" 2>/dev/null || true)
                case "$rnum" in
                    *"$num"*)
                        if [ "$rtx" != "$cmd_ll" ] && [ "$rtx" != "$cmd_ye" ]; then
                            parsed=$(parse_carrier_sms "$rtx")
                            if apply_parsed_usage "$parsed" "$cname"; then
                                LAST_SMS_ID="$cid"
                                save_state
                                got_any=1
                            fi
                        fi
                        ;;
                esac
            fi
            idx=$((idx + 1))
        done
        [ "$got_any" = "1" ] && break
    done
    rm -f /tmp/_q_s0.json /tmp/_q_s1.json
    if [ "$got_any" = "1" ]; then
        echo "已同步 ${cname} 实时流量与话费"
        return 0
    fi
    echo "${cname}(${num})未返回流量/话费数值，请核对指令或在网页校准"
    return 2
}

do_tick() {
    force_save="${1:-0}"
    load_all
    cur_cyc=$(calc_cycle_key "$RESET_DAY")
    need_save="$force_save"

    # Auto rollover on monthly billing day: reset monthly traffic, release cutoff & optionally deduct monthly fee estimate
    if [ "$CYCLE_KEY" != "$cur_cyc" ]; then
        CYCLE_KEY="$cur_cyc"
        SIM_USED_BYTES=0
        RELAY_SAVED_BYTES=0
        LAST_SIM_RAW=$(read_if_bytes rmnet_data0)
        LAST_RELAY_RAW=0
        CUTOFF_ACTIVE=0
        CUTOFF_OVERRIDE_CYC=""
        NOTIFIED_WARN_CYC=""
        NOTIFIED_CRIT_CYC=""
        NOTIFIED_CUT_CYC=""
        LAST_ALERT=""
        clear_cutoff_fw
        if [ -n "$BALANCE_YUAN" ] && [ "${MONTHLY_FEE:-0}" != "0" ]; then
            BALANCE_YUAN=$(awk -v b="$BALANCE_YUAN" -v f="$MONTHLY_FEE" 'BEGIN{printf "%.2f", b - f}')
            save_conf
            LAST_SYNC_NOTE="$(date '+%m-%d') 已扣月租¥${MONTHLY_FEE}"
        else
            LAST_SYNC_NOTE="$(date '+%m-%d') 新账期清零"
        fi
        need_save=1
    fi

    sim_raw=$(read_if_bytes rmnet_data0)
    if [ "$LAST_SIM_RAW" = "0" ] && [ "$sim_raw" != "0" ]; then
        LAST_SIM_RAW="$sim_raw"
    fi
    sim_delta=$(awk -v cur="$sim_raw" -v prev="$LAST_SIM_RAW" 'BEGIN {
        if (cur >= prev) printf "%.0f", cur - prev;
        else printf "%.0f", cur;
    }')
    LAST_SIM_RAW="$sim_raw"

    if [ ! -f /tmp/u60-relay/connected ]; then
        SIM_USED_BYTES=$(awk -v a="$SIM_USED_BYTES" -v b="$sim_delta" 'BEGIN { printf "%.0f", a + b }')
    else
        rif=$(cat /tmp/u60-relay/interface 2>/dev/null || echo "")
        if [ -n "$rif" ]; then
            rel_raw=$(read_if_bytes "$rif")
            if [ "$LAST_RELAY_RAW" = "0" ] && [ "$rel_raw" != "0" ]; then
                LAST_RELAY_RAW="$rel_raw"
            fi
            rel_delta=$(awk -v cur="$rel_raw" -v prev="$LAST_RELAY_RAW" 'BEGIN {
                if (cur >= prev) printf "%.0f", cur - prev;
                else printf "%.0f", cur;
            }')
            LAST_RELAY_RAW="$rel_raw"
            RELAY_SAVED_BYTES=$(awk -v a="$RELAY_SAVED_BYTES" -v b="$rel_delta" 'BEGIN { printf "%.0f", a + b }')
        fi
    fi

    # Refresh Wi-Fi Relay RF telemetry
    update_relay_rf

    # Passive auto-calibration from any incoming operator SMS
    passive_sms_check

    # Daily / billing-day scheduled auto-sync at 09:00 (only for carriers supporting SMS query: non-10099 or custom cmd)
    if [ "$AUTO_SYNC" = "1" ]; then
        today=$(date '+%Y-%m-%d')
        hr=$(date '+%H')
        if [ "$hr" = "09" ] && [ "$LAST_AUTO_SYNC_DAY" != "$today" ]; then
            LAST_AUTO_SYNC_DAY="$today"
            save_state
            set -- $(detect_carrier_cmds)
            if [ "$1" != "10099" ] || [ -n "$SMS_CMD" ]; then
                do_sync_carrier >/dev/null 2>&1 || true
            fi
        fi
    fi

    # Evaluate threshold notifications & cellular auto-cutoff
    check_alerts_and_cutoff

    now_ts=$(date +%s)
    age=$((now_ts - LAST_SAVE_TS))
    if [ "$need_save" = "1" ] || [ "$age" -ge 900 ] || awk -v d="$sim_delta" 'BEGIN{exit !(d >= 20971520)}'; then
        save_state
    fi
    write_tmp_summary
}

case "${1:-status}" in
    tick)
        do_tick "${2:-0}"
        ;;
    daemon)
        echo $$ > "$PIDFILE"
        do_tick 1
        while true; do
            sleep 10
            update_relay_rf
            sleep 10
            update_relay_rf
            sleep 10
            do_tick 0
        done
        ;;
    start|boot)
        if [ -s "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null; then
            do_tick 0
            exit 0
        fi
        trap '' HUP
        nohup /bin/sh "$BASE/quota.sh" daemon >/tmp/u60-quota.log 2>&1 </dev/null &
        ;;
    stop)
        if [ -s "$PIDFILE" ]; then
            kill "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null || true
            rm -f "$PIDFILE"
        fi
        ;;
    sync-carrier)
        do_sync_carrier
        ;;
    set-profile)
        # set-profile <limit_gb> <reset_day> <used_gb> <phone> <balance> <monthly_fee> <auto_sync> [warn_pct] [auto_cutoff] [rem_gb]
        load_all
        [ -n "${2:-}" ] && LIMIT_GB="$2"
        [ -n "${3:-}" ] && { RESET_DAY="$3"; CYCLE_KEY=$(calc_cycle_key "$RESET_DAY"); }
        if [ -n "${11:-}" ]; then
            # Direct remaining-GB calibration takes priority when provided
            rem_in="${11}"
            new_lim=$(awk -v l="$LIMIT_GB" -v r="$rem_in" 'BEGIN{ lv=l+0; rv=r+0; if (lv < 1) lv=200; if (rv > lv) printf "%d", int(rv + 0.999); else printf "%d", lv }')
            LIMIT_GB="$new_lim"
            SIM_USED_BYTES=$(awk -v l="$LIMIT_GB" -v r="$rem_in" 'BEGIN{v=((l+0)-(r+0))*1073741824.0; if(v<0)v=0; printf "%.0f", v}')
            LAST_SIM_RAW=$(read_if_bytes rmnet_data0)
            LAST_SYNC_NOTE="$(date '+%m-%d %H:%M') 剩余流量校准"
        elif [ -n "${4:-}" ]; then
            SIM_USED_BYTES=$(awk -v d="$4" 'BEGIN{v=d*1073741824.0; if(v<0)v=0; printf "%.0f", v}')
            LAST_SIM_RAW=$(read_if_bytes rmnet_data0)
            LAST_SYNC_NOTE="$(date '+%m-%d %H:%M') 手动校准"
        fi
        [ "${5+x}" = "x" ] && SIM_PHONE="$5"
        [ "${6+x}" = "x" ] && BALANCE_YUAN="$6"
        [ -n "${7:-}" ] && MONTHLY_FEE="$7"
        [ -n "${8:-}" ] && AUTO_SYNC="$8"
        [ -n "${9:-}" ] && WARN_PCT="$9"
        [ -n "${10:-}" ] && AUTO_CUTOFF="${10}"
        # If calibrated quota now has remaining balance, release any previous auto-cutoff
        if awk -v l="$LIMIT_GB" -v u="$SIM_USED_BYTES" 'BEGIN{exit !(u < l * 1073741824.0)}'; then
            CUTOFF_ACTIVE=0
            CUTOFF_OVERRIDE_CYC=""
            NOTIFIED_CUT_CYC=""
            clear_cutoff_fw
        fi
        save_conf
        save_state
        check_alerts_and_cutoff
        write_tmp_summary
        echo "套餐、阈值与话费配置已保存"
        ;;
    set-rem)
        load_all
        rem_in="${2:-0}"
        new_lim=$(awk -v l="$LIMIT_GB" -v r="$rem_in" 'BEGIN{ lv=l+0; rv=r+0; if (lv < 1) lv=200; if (rv > lv) printf "%d", int(rv + 0.999); else printf "%d", lv }')
        LIMIT_GB="$new_lim"
        SIM_USED_BYTES=$(awk -v l="$LIMIT_GB" -v r="$rem_in" 'BEGIN{v=((l+0)-(r+0))*1073741824.0; if(v<0)v=0; printf "%.0f", v}')
        LAST_SIM_RAW=$(read_if_bytes rmnet_data0)
        LAST_SYNC_NOTE="$(date '+%m-%d %H:%M') 剩余流量校准"
        if awk -v l="$LIMIT_GB" -v u="$SIM_USED_BYTES" 'BEGIN{exit !(u < l * 1073741824.0)}'; then
            CUTOFF_ACTIVE=0; CUTOFF_OVERRIDE_CYC=""; NOTIFIED_CUT_CYC=""; clear_cutoff_fw
        fi
        save_conf; save_state; check_alerts_and_cutoff; write_tmp_summary
        echo "剩余通用流量已设为 ${rem_in} GB"
        ;;
    set-warn)
        load_all
        wp="${2:-80}"
        [ "$wp" -lt 50 ] 2>/dev/null && wp=50
        [ "$wp" -gt 99 ] 2>/dev/null && wp=99
        WARN_PCT="$wp"
        NOTIFIED_WARN_CYC=""
        save_conf; save_state; check_alerts_and_cutoff; write_tmp_summary
        echo "流量预警阈值已设为 ${WARN_PCT}%"
        ;;
    toggle-cutoff)
        load_all
        if [ "$AUTO_CUTOFF" = "1" ]; then
            AUTO_CUTOFF=0
            CUTOFF_ACTIVE=0
            clear_cutoff_fw
            save_conf; save_state; write_tmp_summary
            echo "已关闭用尽自动断流并恢复蜂窝上网"
        else
            AUTO_CUTOFF=1
            CUTOFF_OVERRIDE_CYC=""
            save_conf; save_state; check_alerts_and_cutoff; write_tmp_summary
            echo "已开启用尽自动断流保护"
        fi
        ;;
    cutoff-now)
        load_all
        CUTOFF_ACTIVE=1
        CUTOFF_OVERRIDE_CYC=""
        LAST_ALERT="$(date '+%m-%d %H:%M') 手动掐断蜂窝流量"
        apply_cutoff_fw
        save_state; write_tmp_summary
        echo "已手动掐断蜂窝流量（中继与短信不受影响）"
        ;;
    restore-now)
        load_all
        CUTOFF_ACTIVE=0
        CUTOFF_OVERRIDE_CYC="$CYCLE_KEY"
        LAST_ALERT="$(date '+%m-%d %H:%M') 手动恢复蜂窝上网"
        clear_cutoff_fw
        save_state; write_tmp_summary
        echo "已恢复蜂窝上网（本账期不再自动掐断）"
        ;;
    toggle-autosync)
        load_all
        [ "$AUTO_SYNC" = "1" ] && AUTO_SYNC=0 || AUTO_SYNC=1
        save_conf
        write_tmp_summary
        [ "$AUTO_SYNC" = "1" ] && echo "已开启扣费日自动同步" || echo "已关闭自动同步"
        ;;
    set-limit)
        load_all; LIMIT_GB="${2:-200}"
        if awk -v l="$LIMIT_GB" -v u="$SIM_USED_BYTES" 'BEGIN{exit !(u < l * 1073741824.0)}'; then
            CUTOFF_ACTIVE=0; CUTOFF_OVERRIDE_CYC=""; NOTIFIED_CUT_CYC=""; clear_cutoff_fw
        fi
        save_conf; save_state; check_alerts_and_cutoff; write_tmp_summary
        echo "月度套餐已设为 ${LIMIT_GB} GB"
        ;;
    set-reset)
        load_all; RESET_DAY="${2:-1}"; CYCLE_KEY=$(calc_cycle_key "$RESET_DAY"); save_conf; save_state; write_tmp_summary
        echo "每月扣费日已设为 ${RESET_DAY} 号"
        ;;
    add-used)
        load_all
        SIM_USED_BYTES=$(awk -v u="$SIM_USED_BYTES" -v d="${2:-0}" 'BEGIN{v=u+d*1073741824.0; if(v<0)v=0; printf "%.0f", v}')
        LAST_SYNC_NOTE="$(date '+%m-%d %H:%M') 手动校准"
        if awk -v l="$LIMIT_GB" -v u="$SIM_USED_BYTES" 'BEGIN{exit !(u < l * 1073741824.0)}'; then
            CUTOFF_ACTIVE=0; CUTOFF_OVERRIDE_CYC=""; NOTIFIED_CUT_CYC=""; clear_cutoff_fw
        fi
        save_state; check_alerts_and_cutoff; write_tmp_summary
        echo "已校准本月已用流量"
        ;;
    reset-month)
        load_all; SIM_USED_BYTES=0; RELAY_SAVED_BYTES=0; LAST_SIM_RAW=$(read_if_bytes rmnet_data0)
        CUTOFF_ACTIVE=0; CUTOFF_OVERRIDE_CYC=""; NOTIFIED_WARN_CYC=""; NOTIFIED_CRIT_CYC=""; NOTIFIED_CUT_CYC=""; LAST_ALERT=""
        clear_cutoff_fw
        LAST_SYNC_NOTE="$(date '+%m-%d %H:%M') 已清零"
        save_state; write_tmp_summary
        echo "已重置本月统计并恢复蜂窝上网"
        ;;
    status)
        [ -f "$TMP_STATE" ] || do_tick 0
        cat "$TMP_STATE"
        ;;
esac
