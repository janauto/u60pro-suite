#!/bin/sh
F="/data/plugins/sms-forwarder/forwarder.sh"
CONF="/data/plugins/sms-forwarder/config.env"
HIST="/data/plugins/sms-forwarder/history.log"

emit_status() {
    ENABLED=0; CHANNEL=bark; BARK_URL=""; WEBHOOK_URL=""; TG_TOKEN=""; TG_CHAT_ID=""
    # shellcheck disable=SC1090
    [ -f "$CONF" ] && . "$CONF" 2>/dev/null || true
    run=0
    [ -s /var/run/u60-smsfwd.pid ] && kill -0 "$(cat /var/run/u60-smsfwd.pid 2>/dev/null)" 2>/dev/null && run=1
    case "$CHANNEL" in
        bark)     ch="Bark (iOS/Mac)" ;;
        feishu)   ch="飞书机器人" ;;
        wecom)    ch="企业微信" ;;
        dingtalk) ch="钉钉机器人" ;;
        telegram) ch="Telegram Bot" ;;
        *)        ch="自定义 Webhook" ;;
    esac
    cfg="未填推送地址"
    [ -n "$BARK_URL$WEBHOOK_URL$TG_TOKEN" ] && cfg="已配置"

    echo "INTERVAL=8"
    echo "CH_LBL=$ch"
    echo "CFG_LBL=$cfg"
    if [ "$ENABLED" = "1" ] && [ "$run" = "1" ]; then
        echo "STATE=运行中"; echo "STATECLASS=ok"
        echo "HEADLINE=短信实时转发已开启"
        echo "SUBLINE=收到新短信 12 秒内自动推送"
        echo "TOGGLE_ACT=act:x:off"; echo "TOGGLE_CLS=svc-danger"; echo "TOGGLE_LBL=关闭短信转发"
    else
        echo "STATE=已关闭"; echo "STATECLASS=muted"
        echo "HEADLINE=短信转发未开启"
        echo "SUBLINE=不占用后台与电量 · 随时开启"
        echo "TOGGLE_ACT=act:x:on"; echo "TOGGLE_CLS=svc-ok"; echo "TOGGLE_LBL=开启短信实时转发"
    fi
    if [ -s "$HIST" ]; then
        last=$(tail -n 3 "$HIST" | tr '\n' ' ')
        echo "HIST=$last"
    else
        echo "HIST=暂无推送记录，请先在 192.168.0.1:9092 配置推送地址"
    fi
}

case "${1:-status}" in
    status|refresh) emit_status ;;
    on)   sh "$F" enable ;;
    off)  sh "$F" disable ;;
    test) sh "$F" test ;;
esac
