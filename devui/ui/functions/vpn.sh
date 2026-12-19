#!/bin/sh
# xpage API 2 adapter for U60 Pro dual-mode Mihomo + App-Style Scrollable Node List
# Zero idle background polling/speedtesting: latency test ONLY runs when user taps "一键测速".
CTL="/data/plugins/mihomo/ctl.sh"
NODES_CTL="/data/plugins/mihomo/nodes.sh"
BASE="/data/plugins/mihomo"
PIDFILE="/var/run/u60pro-mihomo.pid"
MODEFILE="$BASE/current_mode"
AUTOFILE="$BASE/autostart"
LIST_TSV="/tmp/u60-mihomo-nodes.tsv"

is_running() {
    [ -s "$PIDFILE" ] || return 1
    pid=$(cat "$PIDFILE" 2>/dev/null || true)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

html_esc() {
    printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g'
}

emit_status() {
    echo "INTERVAL=60"
    nodes=$(grep -c "^\s*- { name:" "$BASE/config_residential.yaml" 2>/dev/null || echo 0)
    echo "NODES=${nodes} 节点"

    if [ -f "$AUTOFILE" ]; then
        echo "AUTO_CLS=on"
        echo "AUTO_DESC=已开启（重启恢复上次模式）"
    else
        echo "AUTO_CLS="
        echo "AUTO_DESC=已关闭（开机纯直连最省电）"
    fi

    # Read cached node table & current front-hop selection (NO speedtest triggered!)
    cur_front="-"
    auto_now=""
    tested_at="未测速"
    res_ms="-"
    if [ -x "$NODES_CTL" ] || [ -f "$NODES_CTL" ]; then
        meta=$(sh "$NODES_CTL" tsv 2>/dev/null | head -n 4)
        cur_front=$(printf '%s\n' "$meta" | awk -F'\t' '$1=="CURRENT"{print $2}')
        auto_now=$(printf '%s\n' "$meta" | awk -F'\t' '$1=="AUTO_NOW"{print $2}')
        tested_at=$(printf '%s\n' "$meta" | awk -F'\t' '$1=="TESTED_AT"{print $2}')
        rd=$(printf '%s\n' "$meta" | awk -F'\t' '$1=="RES_DELAY"{print $2}')
        if [ "${rd:-0}" -gt 0 ] 2>/dev/null; then res_ms="${rd} ms"
        elif [ "${rd:-0}" -lt 0 ] 2>/dev/null; then res_ms="超时"; fi
    fi

    if is_running; then
        pid=$(cat "$PIDFILE")
        rss_kb=$(awk '/^VmRSS:/ {print $2; exit}' "/proc/$pid/status" 2>/dev/null || echo 0)
        mem_mb=$(awk -v k="${rss_kb:-0}" 'BEGIN {printf "%.1f MB", k/1024}')
        mode=$(cat "$MODEFILE" 2>/dev/null || echo residential)
        echo "RSS=$mem_mb"
        if ip link show mihomo0 >/dev/null 2>&1; then
            echo "TUN=正常"
        else
            echo "TUN=初始化"
        fi
        echo "RES_MS=$res_ms"
        if [ "$cur_front" = "⚡ 自动测速" ] && [ -n "$auto_now" ]; then
            echo "FRONT_NOW=自动 · $auto_now"
            echo "FRONT_DETAIL=⚡ 自动测速 → $auto_now"
        else
            echo "FRONT_NOW=${cur_front:-自动测速}"
            echo "FRONT_DETAIL=${cur_front:-自动测速}"
        fi
        if [ "$mode" = "airport" ]; then
            echo "STATE=运行中"
            echo "STATECLASS=ok"
            echo "HEADLINE=前置机场直连"
            echo "SUBLINE=国内直连 · 海外直走前置节点"
            echo "RES_CLS="
            echo "AIR_CLS=svc-primary"
            echo "OFF_CLS="
            echo "DESC=当前：海外直走所选前置节点，看视频下载更快。"
        else
            echo "STATE=运行中"
            echo "STATECLASS=ok"
            echo "HEADLINE=静态住宅 IP"
            echo "SUBLINE=静态住宅出口 · 链式前置"
            echo "RES_CLS=svc-primary"
            echo "AIR_CLS="
            echo "OFF_CLS="
            echo "DESC=当前：国内直连、YouTube 走前置、AI/海外经前置链式走台湾住宅 IP。"
        fi
    else
        echo "STATE=已关闭"
        echo "STATECLASS=muted"
        echo "HEADLINE=纯直连 · 省电"
        echo "SUBLINE=Mihomo 已停止，零额外耗电"
        echo "RSS=0 MB"
        echo "TUN=未开启"
        echo "RES_MS=-"
        echo "FRONT_NOW=未启动"
        echo "FRONT_DETAIL=请先在「模式」页启动代理"
        echo "RES_CLS="
        echo "AIR_CLS="
        echo "OFF_CLS=svc-primary"
        echo "DESC=当前未开启代理，点击上方任意模式一键启动。"
    fi

    echo "TESTED_AT=${tested_at:-未测速}"

    # Render ALL nodes in one smooth scrollable mobile-app vertical list (left: name, right: latency pill)
    if [ ! -s "$LIST_TSV" ]; then
        echo "NODES_HTML=<div class=\"xnote\">未读取到前置节点列表，请先启动代理或刷新状态。</div>"
    else
        nhtml=""
        idx=0
        while IFS="$(printf '\t')" read -r nm ms sel; do
            [ -n "$nm" ] || continue
            idx=$((idx + 1))
            rcls=""
            dot=""
            if [ "$sel" = "1" ]; then
                rcls=" sel"
                dot="<span class=\"ndot\">●</span>"
            fi
            enm=$(html_esc "$nm")
            sub=""
            if [ "$nm" = "⚡ 自动测速" ] && [ -n "$auto_now" ]; then
                sub="<span class=\"nsub\">优选: $(html_esc "$auto_now")</span>"
            fi
            pcls="npill"
            ptxt="--"
            if [ "$ms" -gt 0 ] 2>/dev/null; then
                ptxt="${ms} ms"
                if [ "$ms" -lt 120 ]; then pcls="npill fast"
                elif [ "$ms" -lt 260 ]; then pcls="npill mid"
                else pcls="npill slow"; fi
            elif [ "$ms" -lt 0 ] 2>/dev/null; then
                ptxt="超时"
                pcls="npill slow"
            fi
            nhtml="${nhtml}<a href=\"act:x:pick:${idx}\" class=\"nrow${rcls}\"><span class=\"nd\">${dot}${enm}${sub}</span><span class=\"np\"><span class=\"${pcls}\">${ptxt}</span></span></a>"
        done < "$LIST_TSV"
        echo "NODES_HTML=$nhtml"
    fi
}

case "${1:-status}" in
    status|refresh)
        emit_status
        ;;
    res)
        if sh "$CTL" start residential >/dev/null 2>&1; then
            echo "已切换：定制静态住宅 IP 模式"
        else
            echo "启动失败，请检查 /tmp/u60pro-mihomo.log"
        fi
        ;;
    air)
        if sh "$CTL" start airport >/dev/null 2>&1; then
            echo "已切换：前置机场直连模式"
        else
            echo "启动失败，请检查 /tmp/u60pro-mihomo.log"
        fi
        ;;
    stop)
        sh "$CTL" stop >/dev/null 2>&1 || true
        echo "已关闭代理（纯直连省电）"
        ;;
    auto)
        if [ -f "$AUTOFILE" ]; then
            sh "$CTL" autostart off >/dev/null 2>&1 || true
            echo "已关闭开机自启（最省电）"
        else
            sh "$CTL" autostart on >/dev/null 2>&1 || true
            echo "已开启开机自动翻墙"
        fi
        ;;
    subup)
        if sh "$CTL" update_sub >/dev/null 2>&1; then
            echo "订阅已更新并重建双模式配置"
        else
            echo "订阅更新失败，请检查网络连接"
        fi
        ;;
    test)
        sh "$NODES_CTL" test 2>&1 || true
        ;;
    pick:*)
        idx="${1#pick:}"
        sh "$NODES_CTL" select-idx "$idx" 2>&1 || true
        ;;
    *)
        echo "未知动作: $1"
        ;;
esac
