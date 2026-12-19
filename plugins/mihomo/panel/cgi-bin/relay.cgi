#!/bin/sh
echo "Content-Type: application/json; charset=utf-8"
echo "Cache-Control: no-store"
echo ""

RELAY="/data/plugins/wifi-relay/relay.sh"

urldecode() {
    printf '%s' "$1" | sed 's/+/ /g' | awk '
    BEGIN { for(i=0;i<256;i++) hex[sprintf("%02X",i)]=sprintf("%c",i); for(i=0;i<256;i++) hex[sprintf("%02x",i)]=sprintf("%c",i) }
    {
        out = ""
        n = length($0)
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

QS="${QUERY_STRING:-}"
if [ "${REQUEST_METHOD:-GET}" = "POST" ] && [ -n "${CONTENT_LENGTH:-}" ] && [ "$CONTENT_LENGTH" -gt 0 ] 2>/dev/null; then
    BODY=$(dd bs=1 count="$CONTENT_LENGTH" 2>/dev/null || true)
    [ -n "$QS" ] && QS="${QS}&${BODY}" || QS="$BODY"
fi

ACTION=""; BAND="5"; SSID=""; PSK=""; ID=""
OLDIFS="$IFS"; IFS='&'
for kv in $QS; do
    case "$kv" in
        action=*) ACTION=$(urldecode "${kv#action=}") ;;
        band=*) BAND=$(urldecode "${kv#band=}") ;;
        ssid=*) SSID=$(urldecode "${kv#ssid=}") ;;
        psk=*) PSK=$(urldecode "${kv#psk=}") ;;
        id=*) ID=$(urldecode "${kv#id=}") ;;
    esac
done
IFS="$OLDIFS"

case "$ACTION" in
    status|"")
        sh "$RELAY" status
        ;;
    scan)
        list=$(sh "$RELAY" scan 2>/dev/null || echo "[]")
        printf '{"ok":true,"networks":%s}\n' "$list"
        ;;
    connect)
        if out=$(sh "$RELAY" connect "$BAND" "$SSID" "$PSK" 2>&1); then
            st=$(sh "$RELAY" status)
            printf '{"ok":true,"msg":"Wi-Fi 中继连接成功","status":%s}\n' "$st"
        else
            esc=$(printf '%s' "$out" | tr '\n' ' ' | tr '"' "'" | cut -c1-240)
            printf '{"ok":false,"error":"%s"}\n' "$esc"
        fi
        ;;
    connect_saved)
        if out=$(sh "$RELAY" connect_saved "$ID" 2>&1); then
            st=$(sh "$RELAY" status)
            printf '{"ok":true,"msg":"已重连保存的上游 Wi-Fi","status":%s}\n' "$st"
        else
            esc=$(printf '%s' "$out" | tr '\n' ' ' | tr '"' "'" | cut -c1-240)
            printf '{"ok":false,"error":"%s"}\n' "$esc"
        fi
        ;;
    delete_saved)
        sh "$RELAY" delete_saved "$ID" >/dev/null 2>&1 || true
        st=$(sh "$RELAY" status)
        printf '{"ok":true,"msg":"已删除保存的 Wi-Fi","status":%s}\n' "$st"
        ;;
    disconnect)
        sh "$RELAY" disconnect >/dev/null 2>&1 || true
        st=$(sh "$RELAY" status)
        printf '{"ok":true,"msg":"已断开中继，恢复双频热点与 5G 手机卡","status":%s}\n' "$st"
        ;;
    *)
        printf '{"ok":false,"error":"unknown action"}\n'
        ;;
esac
