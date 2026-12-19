#!/bin/sh
echo "Content-Type: application/json; charset=utf-8"
echo "Cache-Control: no-store"
echo ""

CTL="/data/plugins/mihomo/ctl.sh"
NODES_CTL="/data/plugins/mihomo/nodes.sh"

urldecode() {
    printf '%s' "$1" | sed 's/+/ /g' | awk '
    BEGIN { for(i=0;i<256;i++) hex[sprintf("%02X",i)]=sprintf("%c",i); for(i=0;i<256;i++) hex[sprintf("%02x",i)]=sprintf("%c",i) }
    {
        out = ""; n = length($0)
        for (i=1; i<=n; i++) {
            c = substr($0, i, 1)
            if (c == "%" && i+2 <= n) {
                code = substr(i+1, 2)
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

ACTION=""; NODE=""
OLDIFS="$IFS"; IFS='&'
for kv in $QS; do
    case "$kv" in
        action=*) ACTION=$(urldecode "${kv#action=}") ;;
        node=*)   NODE=$(urldecode "${kv#node=}") ;;
    esac
done
IFS="$OLDIFS"

case "$ACTION" in
    status|"")
        sh "$CTL" status
        ;;
    residential)
        if out=$(sh "$CTL" start residential 2>&1); then
            st=$(sh "$CTL" status)
            printf '{"ok":true,"msg":"已切换至定制静态住宅 IP 模式","status":%s}\n' "$st"
        else
            esc=$(printf '%s' "$out" | tr '\n' ' ' | tr '"' "'" | cut -c1-240)
            printf '{"ok":false,"error":"%s"}\n' "$esc"
        fi
        ;;
    airport)
        if out=$(sh "$CTL" start airport 2>&1); then
            st=$(sh "$CTL" status)
            printf '{"ok":true,"msg":"已切换至前置机场直连翻墙模式","status":%s}\n' "$st"
        else
            esc=$(printf '%s' "$out" | tr '\n' ' ' | tr '"' "'" | cut -c1-240)
            printf '{"ok":false,"error":"%s"}\n' "$esc"
        fi
        ;;
    stop)
        sh "$CTL" stop >/dev/null 2>&1 || true
        st=$(sh "$CTL" status)
        printf '{"ok":true,"msg":"已关闭代理（纯直连最省电）","status":%s}\n' "$st"
        ;;
    autostart_on)
        sh "$CTL" autostart on >/dev/null 2>&1 || true
        st=$(sh "$CTL" status)
        printf '{"ok":true,"msg":"已开启开机自启","status":%s}\n' "$st"
        ;;
    autostart_off)
        sh "$CTL" autostart off >/dev/null 2>&1 || true
        st=$(sh "$CTL" status)
        printf '{"ok":true,"msg":"已关闭开机自启（开机默认省电直连）","status":%s}\n' "$st"
        ;;
    update_sub)
        if out=$(sh "$CTL" update_sub 2>&1); then
            st=$(sh "$CTL" status)
            printf '{"ok":true,"msg":"机场订阅已更新并重建双模式配置","status":%s}\n' "$st"
        else
            esc=$(printf '%s' "$out" | tr '\n' ' ' | tr '"' "'" | cut -c1-240)
            printf '{"ok":false,"error":"%s"}\n' "$esc"
        fi
        ;;
    nodes)
        sh "$NODES_CTL" json
        ;;
    test_delays)
        if msg=$(sh "$NODES_CTL" test 2>&1); then
            nd=$(sh "$NODES_CTL" json)
            esc=$(printf '%s' "$msg" | tr '\n' ' ' | tr '"' "'")
            printf '{"ok":true,"msg":"%s","data":%s}\n' "$esc" "$nd"
        else
            esc=$(printf '%s' "$msg" | tr '\n' ' ' | tr '"' "'" | cut -c1-240)
            printf '{"ok":false,"error":"%s"}\n' "$esc"
        fi
        ;;
    select_node)
        if msg=$(sh "$NODES_CTL" select "$NODE" 2>&1); then
            nd=$(sh "$NODES_CTL" json)
            esc=$(printf '%s' "$msg" | tr '\n' ' ' | tr '"' "'")
            printf '{"ok":true,"msg":"%s","data":%s}\n' "$esc" "$nd"
        else
            esc=$(printf '%s' "$msg" | tr '\n' ' ' | tr '"' "'" | cut -c1-240)
            printf '{"ok":false,"error":"%s"}\n' "$esc"
        fi
        ;;
    *)
        printf '{"ok":false,"error":"unknown action"}\n'
        ;;
esac
