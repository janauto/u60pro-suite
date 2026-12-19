#!/bin/sh
echo "Content-Type: application/json; charset=utf-8"
echo "Cache-Control: no-store"
echo ""

SMS_CTL="/data/plugins/sms-forwarder/forwarder.sh"
SMS_CONF="/data/plugins/sms-forwarder/config.env"
SMS_HIST="/data/plugins/sms-forwarder/history.log"
QUOTA_CTL="/data/plugins/quota/quota.sh"
APP="/data/plugins/u60pro-devui"
WP_DIR="$APP/wallpapers"

json_esc() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\r\n' '  '
}

urldecode() {
    printf '%s' "$1" | sed 's/+/ /g' | awk '
    BEGIN { for(i=0;i<256;i++) hex[sprintf("%02X",i)]=sprintf("%c",i); for(i=0;i<256;i++) hex[sprintf("%02x",i)]=sprintf("%c",i) }
    {
        out = ""; n = length($0)
        for (i=1; i<=n; i++) {
            c = substr($0, i, 1)
            if (c == "%" && i+2 <= n) {
                code = substr($0, i+1, 2)
                if (code in hex) { out = out hex[code]; i += 2; continue }
            }
            out = out c
        }
        print out
    }'
}

# Handle raw binary JPEG upload before reading text POST body
case "${QUERY_STRING:-}" in
    *action=wp_upload*)
        len="${CONTENT_LENGTH:-0}"
        if [ "$len" -lt 100 ] || [ "$len" -gt 524288 ] 2>/dev/null; then
            printf '{"ok":false,"error":"图片大小超出范围 (需 100B~512KB)"}\n'
            exit 0
        fi
        up_name=""; up_target="both"
        OLDIFS="$IFS"; IFS='&'
        for kv in ${QUERY_STRING:-}; do
            case "$kv" in
                name=*)   up_name=$(urldecode "${kv#name=}") ;;
                target=*) up_target=$(urldecode "${kv#target=}") ;;
            esac
        done
        IFS="$OLDIFS"
        up_name=$(printf '%s' "$up_name" | tr -d '\t\r\n' | cut -c1-32)
        [ -n "$up_name" ] || up_name="我的相片 $(date '+%m-%d %H:%M')"
        tmp="/tmp/u60-wp-upload.$$.jpg"
        dd bs=4096 count=128 of="$tmp" 2>/dev/null || true
        magic=$(head -c 2 "$tmp" | od -An -tx1 | tr -d ' \n')
        if [ "$magic" != "ffd8" ]; then
            rm -f "$tmp"
            printf '{"ok":false,"error":"不是有效的 JPEG 图片"}\n'
            exit 0
        fi
        mkdir -p "$WP_DIR"
        sh "$APP/ui/functions/wallpaper.sh" status >/dev/null 2>&1 || true
        wid="custom_$(date +%s)"
        fn="${wid}.jpg"
        mv -f "$tmp" "$WP_DIR/$fn"
        printf '%s\t%s\t%s\t我的相片\t1\n' "$wid" "$fn" "$up_name" >> "$WP_DIR/catalog.tsv"
        if [ "$up_target" != "library" ]; then
            msg=$(sh "$APP/ui/functions/wallpaper.sh" apply "$wid" "$up_target" 2>&1)
            printf '{"ok":true,"id":"%s","msg":"已加入主题库并应用：%s"}\n' "$wid" "$(json_esc "$msg")"
        else
            printf '{"ok":true,"id":"%s","msg":"相片「%s」已添加到主题库！"}\n' "$wid" "$(json_esc "$up_name")"
        fi
        exit 0
        ;;
esac

QS="${QUERY_STRING:-}"
if [ "${REQUEST_METHOD:-GET}" = "POST" ] && [ -n "${CONTENT_LENGTH:-}" ] && [ "$CONTENT_LENGTH" -gt 0 ] 2>/dev/null; then
    BODY=$(dd bs=1 count="$CONTENT_LENGTH" 2>/dev/null || true)
    [ -n "$QS" ] && QS="${QS}&${BODY}" || QS="$BODY"
fi

ACTION=""; ENABLED=""; CHANNEL=""; BARK_URL=""; WEBHOOK_URL=""; TG_TOKEN=""; TG_CHAT_ID=""
LIMIT_GB=""; RESET_DAY=""; USED_GB=""; REM_GB=""; WARN_PCT=""; AUTO_CUTOFF=""
SIM_PHONE=""; BALANCE_YUAN=""; MONTHLY_FEE=""; AUTO_SYNC=""
WP_ID=""; WP_TARGET="both"; GLASS=""; DIM=""; BLUR=""; TINT=""

OLDIFS="$IFS"; IFS='&'
for kv in $QS; do
    case "$kv" in
        action=*)      ACTION=$(urldecode "${kv#action=}") ;;
        enabled=*)     ENABLED=$(urldecode "${kv#enabled=}") ;;
        channel=*)     CHANNEL=$(urldecode "${kv#channel=}") ;;
        bark_url=*)    BARK_URL=$(urldecode "${kv#bark_url=}") ;;
        webhook_url=*) WEBHOOK_URL=$(urldecode "${kv#webhook_url=}") ;;
        tg_token=*)    TG_TOKEN=$(urldecode "${kv#tg_token=}") ;;
        tg_chat_id=*)  TG_CHAT_ID=$(urldecode "${kv#tg_chat_id=}") ;;
        limit_gb=*)    LIMIT_GB=$(urldecode "${kv#limit_gb=}") ;;
        reset_day=*)   RESET_DAY=$(urldecode "${kv#reset_day=}") ;;
        used_gb=*)     USED_GB=$(urldecode "${kv#used_gb=}") ;;
        rem_gb=*)      REM_GB=$(urldecode "${kv#rem_gb=}") ;;
        warn_pct=*)    WARN_PCT=$(urldecode "${kv#warn_pct=}") ;;
        auto_cutoff=*) AUTO_CUTOFF=$(urldecode "${kv#auto_cutoff=}") ;;
        sim_phone=*)   SIM_PHONE=$(urldecode "${kv#sim_phone=}") ;;
        balance=*)     BALANCE_YUAN=$(urldecode "${kv#balance=}") ;;
        monthly_fee=*) MONTHLY_FEE=$(urldecode "${kv#monthly_fee=}") ;;
        auto_sync=*)   AUTO_SYNC=$(urldecode "${kv#auto_sync=}") ;;
        wp_id=*)       WP_ID=$(urldecode "${kv#wp_id=}") ;;
        target=*)      WP_TARGET=$(urldecode "${kv#target=}") ;;
        glass=*)       GLASS=$(urldecode "${kv#glass=}") ;;
        dim=*)         DIM=$(urldecode "${kv#dim=}") ;;
        blur=*)        BLUR=$(urldecode "${kv#blur=}") ;;
        tint=*)        TINT=$(urldecode "${kv#tint=}") ;;
    esac
done
IFS="$OLDIFS"

emit_status() {
    S_EN=0; S_CH=bark; S_BARK=""; S_WH=""; S_TG_T=""; S_TG_C=""
    if [ -f "$SMS_CONF" ]; then
        S_EN=$(awk -F= '/^ENABLED=/{print $2}' "$SMS_CONF" 2>/dev/null || echo 0)
        S_CH=$(awk -F= '/^CHANNEL=/{print $2}' "$SMS_CONF" 2>/dev/null || echo bark)
        S_BARK=$(awk -F= '/^BARK_URL=/{sub(/^BARK_URL=/,""); print}' "$SMS_CONF" 2>/dev/null || true)
        S_WH=$(awk -F= '/^WEBHOOK_URL=/{sub(/^WEBHOOK_URL=/,""); print}' "$SMS_CONF" 2>/dev/null || true)
        S_TG_T=$(awk -F= '/^TG_TOKEN=/{sub(/^TG_TOKEN=/,""); print}' "$SMS_CONF" 2>/dev/null || true)
        S_TG_C=$(awk -F= '/^TG_CHAT_ID=/{sub(/^TG_CHAT_ID=/,""); print}' "$SMS_CONF" 2>/dev/null || true)
    fi
    S_HIST=$(tail -n 6 "$SMS_HIST" 2>/dev/null | tr '\n' '|' || true)

    sh "$QUOTA_CTL" tick 0 >/dev/null 2>&1 || true
    Q_LIM=200; Q_DAY=1; Q_WARN=80; Q_ACUT=1; Q_CACT=0; Q_ALVL=0; Q_LALERT="无"
    Q_PCT=0; Q_USED=0.00; Q_REM=200.00; Q_SAVED=0.00; Q_CYC="-"
    Q_PHONE=""; Q_OPER="移动网络"; Q_SLOT=1; Q_ICCID="----"; Q_BAL="未同步"; Q_BALRAW=""; Q_FEE=0; Q_AUTO=1; Q_NBD=0; Q_NBDT="-"; Q_NOTE="未同步"
    if [ -f /tmp/u60-quota.state ]; then
        Q_LIM=$(awk -F= '/^LIMIT_GB=/{print $2}' /tmp/u60-quota.state)
        Q_DAY=$(awk -F= '/^RESET_DAY=/{print $2}' /tmp/u60-quota.state)
        Q_WARN=$(awk -F= '/^WARN_PCT=/{print $2}' /tmp/u60-quota.state)
        Q_ACUT=$(awk -F= '/^AUTO_CUTOFF=/{print $2}' /tmp/u60-quota.state)
        Q_CACT=$(awk -F= '/^CUTOFF_ACTIVE=/{print $2}' /tmp/u60-quota.state)
        Q_ALVL=$(awk -F= '/^ALERT_LEVEL=/{print $2}' /tmp/u60-quota.state)
        Q_LALERT=$(awk -F= '/^LAST_ALERT=/{sub(/^LAST_ALERT=/,""); print}' /tmp/u60-quota.state)
        Q_PCT=$(awk -F= '/^PCT=/{print $2}' /tmp/u60-quota.state)
        Q_USED=$(awk -F= '/^USED_GB=/{print $2}' /tmp/u60-quota.state)
        Q_REM=$(awk -F= '/^REM_GB=/{print $2}' /tmp/u60-quota.state)
        Q_SAVED=$(awk -F= '/^SAVED_GB=/{print $2}' /tmp/u60-quota.state)
        Q_CYC=$(awk -F= '/^CYCLE_KEY=/{print $2}' /tmp/u60-quota.state)
        Q_PHONE=$(awk -F= '/^SIM_PHONE=/{sub(/^SIM_PHONE=/,""); print}' /tmp/u60-quota.state)
        Q_OPER=$(awk -F= '/^SIM_OPER=/{sub(/^SIM_OPER=/,""); print}' /tmp/u60-quota.state)
        Q_SLOT=$(awk -F= '/^SIM_SLOT=/{print $2}' /tmp/u60-quota.state)
        Q_ICCID=$(awk -F= '/^ICCID_TAIL=/{print $2}' /tmp/u60-quota.state)
        Q_BAL=$(awk -F= '/^BALANCE_DISP=/{sub(/^BALANCE_DISP=/,""); print}' /tmp/u60-quota.state)
        Q_BALRAW=$(awk -F= '/^BALANCE_RAW=/{sub(/^BALANCE_RAW=/,""); print}' /tmp/u60-quota.state)
        Q_FEE=$(awk -F= '/^MONTHLY_FEE=/{print $2}' /tmp/u60-quota.state)
        Q_AUTO=$(awk -F= '/^AUTO_SYNC=/{print $2}' /tmp/u60-quota.state)
        Q_NBD=$(awk -F= '/^NEXT_BILL_DAYS=/{print $2}' /tmp/u60-quota.state)
        Q_NBDT=$(awk -F= '/^NEXT_BILL_DATE=/{sub(/^NEXT_BILL_DATE=/,""); print}' /tmp/u60-quota.state)
        Q_NOTE=$(awk -F= '/^SYNC_NOTE=/{sub(/^SYNC_NOTE=/,""); print}' /tmp/u60-quota.state)
    fi

    R_ON=0; R_SSID=""; R_RSSI=0; R_QUAL=""; R_RX=0; R_TX=0; R_CH=0; R_WD=""; R_IP=""; R_GW=""
    if [ -f /tmp/u60-relay/connected ] && [ -f /tmp/u60-relay/link.state ]; then
        R_ON=1
        R_SSID=$(cat /tmp/u60-relay/ssid 2>/dev/null || true)
        R_RSSI=$(awk -F= '/^RSSI=/{print $2}' /tmp/u60-relay/link.state)
        R_QUAL=$(awk -F= '/^QUAL=/{print $2}' /tmp/u60-relay/link.state)
        R_RX=$(awk -F= '/^RX_MBPS=/{print $2}' /tmp/u60-relay/link.state)
        R_TX=$(awk -F= '/^TX_MBPS=/{print $2}' /tmp/u60-relay/link.state)
        R_CH=$(awk -F= '/^CH=/{print $2}' /tmp/u60-relay/link.state)
        R_WD=$(awk -F= '/^WIDTH=/{sub(/^WIDTH=/,""); print}' /tmp/u60-relay/link.state)
        R_IP=$(awk -F= '/^IP=/{print $2}' /tmp/u60-relay/link.state)
        R_GW=$(awk -F= '/^GW=/{print $2}' /tmp/u60-relay/link.state)
    fi

    sh "$APP/ui/functions/wallpaper.sh" status >/dev/null 2>&1 || true
    W_ON=0; W_LOCK="未启用"; W_HOME="未启用"; W_SCOPE="both"
    W_GLASS=64; W_DIM=20; W_BLUR=46; W_TINT=4
    [ -f "$APP/wallpaper_lock.jpg" ] && { W_ON=1; W_LOCK=$(cat "$APP/.wp_lock_name" 2>/dev/null || echo "自定义"); }
    [ -f "$APP/wallpaper_home.jpg" ] && { W_ON=1; W_HOME=$(cat "$APP/.wp_home_name" 2>/dev/null || echo "自定义"); }
    if [ "$W_ON" = "0" ] && [ -f "$APP/wallpaper.jpg" ]; then
        W_ON=1
        W_LOCK=$(cat "$APP/.wallpaper_name" 2>/dev/null || echo "自定义")
        W_HOME="$W_LOCK"
    fi
    if [ -f "$APP/wallpaper.conf" ]; then
        W_GLASS=$(awk -F= '/^glass=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo 64)
        W_DIM=$(awk -F= '/^dim=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo 20)
        W_BLUR=$(awk -F= '/^blur=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo 46)
        W_TINT=$(awk -F= '/^tint=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo 4)
        W_SCOPE=$(awk -F= '/^scope=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo both)
    fi
    W_CAT="["
    first=1
    if [ -f "$WP_DIR/catalog.tsv" ]; then
        while IFS="$(printf '\t')" read -r cid cfn cnm ctag ccus; do
            [ -n "$cid" ] && [ -f "$WP_DIR/$cfn" ] || continue
            [ "$first" = "1" ] && first=0 || W_CAT="${W_CAT},"
            W_CAT="${W_CAT}{\"id\":\"$(json_esc "$cid")\",\"file\":\"$(json_esc "$cfn")\",\"name\":\"$(json_esc "$cnm")\",\"tag\":\"$(json_esc "$ctag")\",\"custom\":$( [ "$ccus" = "1" ] && echo true || echo false )}"
        done < "$WP_DIR/catalog.tsv"
    fi
    W_CAT="${W_CAT}]"

    printf '{"ok":true,"sms":{"enabled":%s,"channel":"%s","bark_url":"%s","webhook_url":"%s","tg_token":"%s","tg_chat_id":"%s","history":"%s"},"quota":{"limit_gb":%s,"reset_day":%s,"warn_pct":%s,"auto_cutoff":%s,"cutoff_active":%s,"alert_level":%s,"last_alert":"%s","pct":%s,"used_gb":"%s","rem_gb":"%s","saved_gb":"%s","cycle":"%s","sim_phone":"%s","sim_oper":"%s","sim_slot":"%s","iccid_tail":"%s","balance_disp":"%s","balance_raw":"%s","monthly_fee":"%s","auto_sync":%s,"next_bill_days":"%s","next_bill_date":"%s","sync_note":"%s"},"relay_rf":{"on":%s,"ssid":"%s","rssi":%s,"qual":"%s","rx_mbps":%s,"tx_mbps":%s,"ch":%s,"width":"%s","ip":"%s","gw":"%s"},"wallpaper":{"on":%s,"scope":"%s","lock_name":"%s","home_name":"%s","glass":%s,"dim":%s,"blur":%s,"tint":%s,"catalog":%s}}\n' \
        "${S_EN:-0}" "$(json_esc "$S_CH")" "$(json_esc "$S_BARK")" "$(json_esc "$S_WH")" "$(json_esc "$S_TG_T")" "$(json_esc "$S_TG_C")" "$(json_esc "$S_HIST")" \
        "${Q_LIM:-200}" "${Q_DAY:-1}" "${Q_WARN:-80}" "${Q_ACUT:-1}" "${Q_CACT:-0}" "${Q_ALVL:-0}" "$(json_esc "${Q_LALERT:-无}")" \
        "${Q_PCT:-0}" "$Q_USED" "$Q_REM" "$Q_SAVED" "$(json_esc "$Q_CYC")" \
        "$(json_esc "$Q_PHONE")" "$(json_esc "$Q_OPER")" "${Q_SLOT:-1}" "$(json_esc "$Q_ICCID")" \
        "$(json_esc "$Q_BAL")" "$(json_esc "$Q_BALRAW")" "${Q_FEE:-0}" "${Q_AUTO:-1}" "${Q_NBD:-0}" "$(json_esc "$Q_NBDT")" "$(json_esc "$Q_NOTE")" \
        "$R_ON" "$(json_esc "$R_SSID")" "${R_RSSI:-0}" "$(json_esc "$R_QUAL")" "${R_RX:-0}" "${R_TX:-0}" "${R_CH:-0}" "$(json_esc "$R_WD")" "$(json_esc "$R_IP")" "$(json_esc "$R_GW")" \
        "$W_ON" "$(json_esc "$W_SCOPE")" "$(json_esc "$W_LOCK")" "$(json_esc "$W_HOME")" "${W_GLASS:-64}" "${W_DIM:-20}" "${W_BLUR:-46}" "${W_TINT:-4}" "$W_CAT"
}

case "$ACTION" in
    status|"")
        emit_status
        ;;
    sms_save)
        mkdir -p /data/plugins/sms-forwarder
        en="${ENABLED:-0}"
        [ "$en" = "1" ] || en=0
        ch="${CHANNEL:-bark}"
        # Strip newlines/quotes for safe env sourcing
        sb=$(printf '%s' "$BARK_URL" | tr -d '\r\n"'\''')
        sw=$(printf '%s' "$WEBHOOK_URL" | tr -d '\r\n"'\''')
        st=$(printf '%s' "$TG_TOKEN" | tr -d '\r\n"'\''')
        sc=$(printf '%s' "$TG_CHAT_ID" | tr -d '\r\n"'\''')
        cat > "$SMS_CONF" <<EOF
ENABLED=$en
CHANNEL=$ch
BARK_URL=$sb
WEBHOOK_URL=$sw
TG_TOKEN=$st
TG_CHAT_ID=$sc
POLL_SEC=12
EOF
        if [ "$en" = "1" ]; then sh "$SMS_CTL" start >/dev/null 2>&1 || true
        else sh "$SMS_CTL" stop >/dev/null 2>&1 || true; fi
        printf '{"ok":true,"msg":"短信转发配置已保存"}\n'
        ;;
    sms_test)
        out=$(sh "$SMS_CTL" test 2>&1)
        rc=$?
        if [ "$rc" = "0" ]; then
            printf '{"ok":true,"msg":"%s"}\n' "$(json_esc "$out")"
        else
            printf '{"ok":false,"error":"%s"}\n' "$(json_esc "$out")"
        fi
        ;;
    quota_save)
        sp=$(printf '%s' "$SIM_PHONE" | tr -d '\r\n"'\''')
        sb=$(printf '%s' "$BALANCE_YUAN" | tr -d '\r\n"'\''')
        sh "$QUOTA_CTL" set-profile "$LIMIT_GB" "$RESET_DAY" "$USED_GB" "$sp" "$sb" "${MONTHLY_FEE:-0}" "${AUTO_SYNC:-1}" "${WARN_PCT:-80}" "${AUTO_CUTOFF:-1}" "$REM_GB" >/dev/null 2>&1 || true
        printf '{"ok":true,"msg":"套餐、阈值、断流与话费配置已保存"}\n'
        ;;
    quota_cutoff)
        out=$(sh "$QUOTA_CTL" cutoff-now 2>&1)
        printf '{"ok":true,"msg":"%s"}\n' "$(json_esc "$out")"
        ;;
    quota_restore)
        out=$(sh "$QUOTA_CTL" restore-now 2>&1)
        printf '{"ok":true,"msg":"%s"}\n' "$(json_esc "$out")"
        ;;
    quota_sync)
        out=$(sh "$QUOTA_CTL" sync-carrier 2>&1)
        rc=$?
        if [ "$rc" = "0" ]; then
            printf '{"ok":true,"msg":"%s"}\n' "$(json_esc "$out")"
        else
            printf '{"ok":false,"error":"%s"}\n' "$(json_esc "$out")"
        fi
        ;;
    wp_select)
        msg="融合风格与玻璃参数已更新"
        if [ "$WP_ID" = "off" ]; then
            msg=$(sh "$APP/ui/functions/wallpaper.sh" clear "${WP_TARGET:-both}" 2>&1)
        elif [ -n "$WP_ID" ]; then
            msg=$(sh "$APP/ui/functions/wallpaper.sh" apply "$WP_ID" "${WP_TARGET:-both}" 2>&1)
        fi
        if [ -n "$GLASS" ] || [ -n "$DIM" ] || [ -n "$BLUR" ] || [ -n "$TINT" ]; then
            cur_sc=$(awk -F= '/^scope=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo both)
            cur_g=$(awk -F= '/^glass=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo 64)
            cur_d=$(awk -F= '/^dim=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo 20)
            cur_b=$(awk -F= '/^blur=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo 46)
            cur_t=$(awk -F= '/^tint=/{print $2; exit}' "$APP/wallpaper.conf" 2>/dev/null || echo 4)
            printf 'glass=%s\ndim=%s\ntint=%s\nblur=%s\nlive=2\nscope=%s\n' \
                "${GLASS:-$cur_g}" "${DIM:-$cur_d}" "${TINT:-$cur_t}" "${BLUR:-$cur_b}" "${cur_sc:-both}" > "$APP/wallpaper.conf.tmp"
            mv -f "$APP/wallpaper.conf.tmp" "$APP/wallpaper.conf"
        fi
        printf '{"ok":true,"msg":"%s（约 1 秒生效）"}\n' "$(json_esc "$msg")"
        ;;
    wp_delete)
        row=$(awk -F'\t' -v id="$WP_ID" '$1==id && $5=="1" {print; exit}' "$WP_DIR/catalog.tsv" 2>/dev/null || true)
        if [ -z "$row" ]; then
            printf '{"ok":false,"error":"仅支持删除自定义上传的相片"}\n'
        else
            fn=$(printf '%s' "$row" | cut -f2)
            rm -f "$WP_DIR/$fn"
            awk -F'\t' -v id="$WP_ID" '$1!=id {print}' "$WP_DIR/catalog.tsv" > "$WP_DIR/catalog.tsv.tmp"
            mv -f "$WP_DIR/catalog.tsv.tmp" "$WP_DIR/catalog.tsv"
            printf '{"ok":true,"msg":"已从主题库删除该相片"}\n'
        fi
        ;;
    *)
        printf '{"ok":false,"error":"unknown action"}\n'
        ;;
esac
