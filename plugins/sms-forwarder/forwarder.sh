#!/bin/sh
# U60 Pro Ultra-Lightweight SMS Real-Time Forwarder (Bark / Feishu / WeCom / DingTalk / Telegram / Webhook)
# Zero impact on stock zte_topsw_wms; reads cached zwrt-datad HTTP state every 12s.
set -u

BASE="/data/plugins/sms-forwarder"
CONF="$BASE/config.env"
LAST_FILE="$BASE/last_id"
HIST="$BASE/history.log"
PIDFILE="/var/run/u60-smsfwd.pid"
mkdir -p "$BASE"

init_conf() {
    [ -f "$CONF" ] || cat > "$CONF" <<'EOF'
ENABLED=0
CHANNEL=bark
BARK_URL=
WEBHOOK_URL=
TG_TOKEN=
TG_CHAT_ID=
POLL_SEC=12
EOF
}

load_conf() {
    init_conf
    ENABLED=0; CHANNEL=bark; BARK_URL=""; WEBHOOK_URL=""; TG_TOKEN=""; TG_CHAT_ID=""; POLL_SEC=12
    # shellcheck disable=SC1090
    . "$CONF" 2>/dev/null || true
}

json_esc() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/	/\\t/g' | awk 'BEGIN{ORS=""}{if(NR>1)printf "\\n"; print}'
}

log_hist() {
    ts=$(date '+%m-%d %H:%M:%S')
    printf '[%s] %s\n' "$ts" "$1" >> "$HIST"
    tail -n 25 "$HIST" > "$HIST.tmp" 2>/dev/null && mv -f "$HIST.tmp" "$HIST"
}

send_push() {
    title="$1"
    body="$2"
    load_conf
    et=$(json_esc "$title")
    eb=$(json_esc "$body")
    rc=1
    case "$CHANNEL" in
        bark)
            if [ -z "$BARK_URL" ]; then
                echo "未配置 Bark 推送地址"
                return 1
            fi
            u=$(printf '%s' "$BARK_URL" | sed 's:/*$::')
            # Bark JSON POST API works cleanly with UTF-8 Chinese and special characters
            code=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST "$u" \
                -H 'Content-Type: application/json; charset=utf-8' \
                -d "{\"title\":\"$et\",\"body\":\"$eb\",\"group\":\"U60 Pro\"}" 2>/dev/null || echo 000)
            [ "$code" = "200" ] && rc=0
            ;;
        feishu)
            [ -z "$WEBHOOK_URL" ] && { echo "未配置飞书 Webhook"; return 1; }
            code=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST "$WEBHOOK_URL" \
                -H 'Content-Type: application/json' \
                -d "{\"msg_type\":\"text\",\"content\":{\"text\":\"$et\\n$eb\"}}" 2>/dev/null || echo 000)
            [ "$code" = "200" ] && rc=0
            ;;
        wecom)
            [ -z "$WEBHOOK_URL" ] && { echo "未配置企业微信 Webhook"; return 1; }
            code=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST "$WEBHOOK_URL" \
                -H 'Content-Type: application/json' \
                -d "{\"msgtype\":\"text\",\"text\":{\"content\":\"$et\\n$eb\"}}" 2>/dev/null || echo 000)
            [ "$code" = "200" ] && rc=0
            ;;
        dingtalk)
            [ -z "$WEBHOOK_URL" ] && { echo "未配置钉钉 Webhook"; return 1; }
            code=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST "$WEBHOOK_URL" \
                -H 'Content-Type: application/json' \
                -d "{\"msgtype\":\"text\",\"text\":{\"content\":\"$et\\n$eb\"}}" 2>/dev/null || echo 000)
            [ "$code" = "200" ] && rc=0
            ;;
        telegram)
            [ -z "$TG_TOKEN" ] || [ -z "$TG_CHAT_ID" ] && { echo "未配置 Telegram Token/ChatID"; return 1; }
            code=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
                -H 'Content-Type: application/json' \
                -d "{\"chat_id\":\"$TG_CHAT_ID\",\"text\":\"$et\\n$eb\"}" 2>/dev/null || echo 000)
            [ "$code" = "200" ] && rc=0
            ;;
        webhook)
            [ -z "$WEBHOOK_URL" ] && { echo "未配置 Webhook 地址"; return 1; }
            code=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST "$WEBHOOK_URL" \
                -H 'Content-Type: application/json' \
                -d "{\"title\":\"$et\",\"body\":\"$eb\"}" 2>/dev/null || echo 000)
            case "$code" in 2*) rc=0 ;; esac
            ;;
    esac
    if [ "$rc" = "0" ]; then
        log_hist "推送成功($CHANNEL): $title"
        echo "推送成功 ($CHANNEL)"
        return 0
    else
        log_hist "推送失败($CHANNEL HTTP ${code:-err}): $title"
        echo "推送失败 ($CHANNEL HTTP ${code:-err})"
        return 1
    fi
}

poll_once() {
    load_conf
    [ "$ENABLED" = "1" ] || return 0
    json=$(curl -sS -m 3 http://127.0.0.1:9460/state 2>/dev/null || true)
    [ -n "$json" ] || return 0

    ids=$(printf '%s' "$json" | jsonfilter -e '@.sms.list[@].id' 2>/dev/null || true)
    [ -n "$ids" ] || return 0

    max_id=0
    for id in $ids; do
        case "$id" in *[!0-9]*|"") continue ;; esac
        [ "$id" -gt "$max_id" ] && max_id="$id"
    done

    # First run: seed last_id without spamming historical SMS
    if [ ! -f "$LAST_FILE" ]; then
        echo "$max_id" > "$LAST_FILE"
        log_hist "初始化监听基线 ID=$max_id"
        return 0
    fi

    last_id=$(cat "$LAST_FILE" 2>/dev/null || echo 0)
    case "$last_id" in *[!0-9]*|"") last_id=0 ;; esac
    [ "$max_id" -le "$last_id" ] && return 0

    # Forward each new SMS in chronological order (lowest new id first)
    idx=0
    while true; do
        cid=$(printf '%s' "$json" | jsonfilter -e "@.sms.list[$idx].id" 2>/dev/null || true)
        [ -n "$cid" ] || break
        case "$cid" in *[!0-9]*) idx=$((idx + 1)); continue ;; esac
        if [ "$cid" -gt "$last_id" ]; then
            num=$(printf '%s' "$json" | jsonfilter -e "@.sms.list[$idx].num" 2>/dev/null || echo "未知号码")
            dt=$(printf '%s' "$json" | jsonfilter -e "@.sms.list[$idx].date" 2>/dev/null || echo "")
            txt=$(printf '%s' "$json" | jsonfilter -e "@.sms.list[$idx].text" 2>/dev/null || echo "")
            # Suppress carrier quota-sync query replies within 60s of an active sync
            skip=0
            if [ -f /tmp/u60-quota-sync.ts ]; then
                sts=$(cat /tmp/u60-quota-sync.ts 2>/dev/null || echo 0)
                nowts=$(date +%s)
                if [ $((nowts - sts)) -le 60 ] 2>/dev/null; then
                    case "$num" in *10099*|*10086*|*10010*|*10001*) skip=1 ;; esac
                fi
            fi
            [ "$skip" = "0" ] && send_push "U60 Pro 短信 · $num" "$txt${dt:+ ($dt)}" >/dev/null 2>&1 || true
        fi
        idx=$((idx + 1))
        [ "$idx" -ge 32 ] && break
    done
    echo "$max_id" > "$LAST_FILE"
}

case "${1:-status}" in
    daemon)
        echo $$ > "$PIDFILE"
        while true; do
            load_conf
            [ "$ENABLED" = "1" ] && poll_once
            sleep "${POLL_SEC:-12}"
        done
        ;;
    start|boot)
        load_conf
        if [ -s "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null; then
            exit 0
        fi
        [ "$ENABLED" = "1" ] || exit 0
        trap '' HUP
        nohup /bin/sh "$BASE/forwarder.sh" daemon >/tmp/u60-smsfwd.log 2>&1 </dev/null &
        ;;
    stop)
        if [ -s "$PIDFILE" ]; then
            kill "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null || true
            rm -f "$PIDFILE"
        fi
        ;;
    enable)
        load_conf
        ENABLED=1
        cat > "$CONF" <<EOF
ENABLED=1
CHANNEL=$CHANNEL
BARK_URL=$BARK_URL
WEBHOOK_URL=$WEBHOOK_URL
TG_TOKEN=$TG_TOKEN
TG_CHAT_ID=$TG_CHAT_ID
POLL_SEC=$POLL_SEC
EOF
        sh "$BASE/forwarder.sh" start
        echo "短信转发已开启"
        ;;
    disable)
        load_conf
        ENABLED=0
        cat > "$CONF" <<EOF
ENABLED=0
CHANNEL=$CHANNEL
BARK_URL=$BARK_URL
WEBHOOK_URL=$WEBHOOK_URL
TG_TOKEN=$TG_TOKEN
TG_CHAT_ID=$TG_CHAT_ID
POLL_SEC=$POLL_SEC
EOF
        sh "$BASE/forwarder.sh" stop
        echo "短信转发已关闭"
        ;;
    test)
        send_push "U60 Pro 短信转发测试" "连接正常！收到新短信将第一时间推送到此设备。"
        ;;
    push)
        send_push "${2:-U60 Pro 提醒}" "${3:-}"
        ;;
    status)
        load_conf
        run=0
        [ -s "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null && run=1
        echo "ENABLED=$ENABLED"
        echo "RUNNING=$run"
        echo "CHANNEL=$CHANNEL"
        echo "HAS_TARGET=$( [ -n "$BARK_URL$WEBHOOK_URL$TG_TOKEN" ] && echo 1 || echo 0 )"
        ;;
esac
