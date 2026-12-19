#!/bin/sh
RELAY="/data/plugins/wifi-relay/relay.sh"
PROFILES="/data/plugins/wifi-relay/profiles"
RUN="/tmp/u60-relay"
UI_RUN="/tmp/u60-relay-ui"
mkdir -p "$UI_RUN"
chmod 700 "$UI_RUN"

SCAN_FILE="$UI_RUN/scan.tsv"
PAGE_FILE="$UI_RUN/page"
SEL_SSID="$UI_RUN/sel_ssid"
SEL_BAND="$UI_RUN/sel_band"
SEL_SEC="$UI_RUN/sel_sec"
PWD_FILE="$UI_RUN/pwd"
KB_FILE="$UI_RUN/kb"
EYE_FILE="$UI_RUN/eye"

html_esc() {
    printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g'
}

do_scan() {
    scan_if="wlan2"
    if [ -f "$RUN/interface" ] && [ "$(cat "$RUN/interface" 2>/dev/null || true)" = "wlan2" ]; then
        scan_if="wlan0"
    fi
    iw dev "$scan_if" scan 2>/dev/null | awk '
    function hexval(h,   i,c,v) {
        v = 0
        for (i=1; i<=length(h); i++) {
            c = substr(h,i,1)
            if (c >= "0" && c <= "9") v = v*16 + (c - "0")
            else if (c >= "a" && c <= "f") v = v*16 + (index("abcdef", c) + 9)
            else if (c >= "A" && c <= "F") v = v*16 + (index("ABCDEF", c) + 9)
        }
        return v
    }
    function decode_ssid(s,   out,i,n,ch,hx) {
        out = ""; n = length(s)
        for (i=1; i<=n; i++) {
            ch = substr(s, i, 1)
            if (ch == "\\" && substr(s, i+1, 1) == "x" && i+3 <= n) {
                hx = substr(s, i+2, 2)
                if (hx ~ /^[0-9a-fA-F][0-9a-fA-F]$/) {
                    out = out sprintf("%c", hexval(hx))
                    i += 3
                    continue
                }
            }
            out = out ch
        }
        return out
    }
    function flush() {
        if (ssid == "" || ssid ~ /^\\x00/) return
        dssid = decode_ssid(ssid)
        gsub(/\t|\r|\n/, " ", dssid)
        band = (freq >= 5000 ? 5 : 2)
        key = band "|" dssid
        if (!(key in best) || sig > best[key]) {
            best[key] = sig
            b_ssid[key] = dssid
            b_band[key] = band
            b_sec[key] = sec
        }
    }
    /^BSS / { flush(); ssid=""; freq=0; sig=-100; sec="WPA"; next }
    /^\tfreq:/ { freq = int($2); next }
    /^\tsignal:/ { sig = int($2); next }
    /^\tSSID:/ {
        s = $0; sub(/^\tSSID:[ \t]*/, "", s); ssid = s; next
    }
    /capability:.*Privacy/ { sec = "WPA"; next }
    END {
        flush()
        for (k in best) {
            printf "%d\t%d\t%s\t%s\n", best[k], b_band[k], b_sec[k], b_ssid[k]
        }
    }
    ' | sort -rn > "$SCAN_FILE.tmp" && mv -f "$SCAN_FILE.tmp" "$SCAN_FILE"
    echo "1" > "$PAGE_FILE"
}

render_kb() {
    mode=$(cat "$KB_FILE" 2>/dev/null || echo "low")
    case "$mode" in
        up)
            r1="Q W E R T Y U I O P"
            r2="A S D F G H J K L"
            r3="Z X C V B N M"
            ;;
        num)
            r1="1 2 3 4 5 6 7 8 9 0"
            r2="- _ . @ ! # $ % *"
            r3="+ = ? /"
            ;;
        sym)
            r1="! @ # $ % ^ & * ( )"
            r2="- _ + = . , : ; ?"
            r3="/ ~"
            ;;
        *)
            mode="low"
            r1="q w e r t y u i o p"
            r2="a s d f g h j k l"
            r3="z x c v b n m"
            ;;
    esac

    emit_row() {
        out="<div class=\"kb-row\">"
        for ch in $1; do
            case "$ch" in
                [A-Za-z0-9]) act="act:x:c:$ch"; lbl="$ch" ;;
                "-") act="act:x:s:hyp"; lbl="-" ;;
                "_") act="act:x:s:und"; lbl="_" ;;
                ".") act="act:x:s:dot"; lbl="." ;;
                ",") act="act:x:s:com"; lbl="," ;;
                "@") act="act:x:s:at"; lbl="@" ;;
                "!") act="act:x:s:excl"; lbl="!" ;;
                "#") act="act:x:s:hash"; lbl="#" ;;
                '$') act="act:x:s:dlr"; lbl="$" ;;
                "%") act="act:x:s:pct"; lbl="%" ;;
                "^") act="act:x:s:car"; lbl="^" ;;
                "&") act="act:x:s:amp"; lbl="&amp;" ;;
                "*") act="act:x:s:ast"; lbl="*" ;;
                "(") act="act:x:s:lp"; lbl="(" ;;
                ")") act="act:x:s:rp"; lbl=")" ;;
                "+") act="act:x:s:pls"; lbl="+" ;;
                "=") act="act:x:s:eq"; lbl="=" ;;
                ":") act="act:x:s:col"; lbl=":" ;;
                ";") act="act:x:s:sc"; lbl=";" ;;
                "?") act="act:x:s:qm"; lbl="?" ;;
                "/") act="act:x:s:sl"; lbl="/" ;;
                "~") act="act:x:s:til"; lbl="~" ;;
                *) continue ;;
            esac
            out="${out}<a href=\"${act}\" class=\"kb-k\">${lbl}</a>"
        done
        out="${out}</div>"
        printf '%s' "$out"
    }

    h1=$(emit_row "$r1")
    h2=$(emit_row "$r2")
    h3=$(emit_row "$r3")
    h4='<div class="kb-row"><a href="act:x:s:sp" class="kb-k kb-w">空格</a><a href="act:x:clr" class="kb-k kb-clr">清空</a><a href="act:x:bksp" class="kb-k kb-del">退格</a></div>'
    printf '%s%s%s%s' "$h1" "$h2" "$h3" "$h4"
}

emit_status() {
    # 1. VPN status & saved cellular GB
    vpn_short="未开启"
    if [ -s /var/run/u60pro-mihomo.pid ] && kill -0 "$(cat /var/run/u60pro-mihomo.pid 2>/dev/null)" 2>/dev/null; then
        m=$(cat /data/plugins/mihomo/current_mode 2>/dev/null || echo residential)
        if [ "$m" = "airport" ]; then echo "VPN=已开启（前置机场）"; vpn_short="机场直连"
        else echo "VPN=已开启（静态住宅IP）"; vpn_short="静态住宅"; fi
    else
        echo "VPN=未开启（纯中继直连）"
    fi
    saved_gb=$(awk -F= '/^SAVED_GB=/{print $2}' /tmp/u60-quota.state 2>/dev/null || echo "0.00")
    echo "VPN_SHORT=$vpn_short"
    echo "SAVED=${saved_gb:-0.00} GB"

    # 2. Relay connection status + full live RF telemetry
    # Detect ANY active relay state (connected, weak, or disconnected/stuck!) so the 5G switch button NEVER vanishes!
    active=0
    conn=0
    ifn=$(cat "$RUN/interface" 2>/dev/null || true)
    if [ -f "$RUN/connected" ] || [ -f "$RUN/rules-owned" ] || [ -s "$RUN/wpa.pid" ]; then
        active=1
    elif [ -n "$ifn" ] && iw dev "$ifn" info 2>/dev/null | grep -q 'type managed'; then
        active=1
    elif iw dev wlan2 info 2>/dev/null | grep -q 'type managed' || iw dev wlan0 info 2>/dev/null | grep -q 'type managed'; then
        active=1
    fi

    if [ ! -f /data/plugins/wifi-relay/no_autofallback ]; then
        echo "FB_CLS=on"
        echo "FB_DESC=已开启 · 上游断联 30 秒自动切回 5G 卡"
    else
        echo "FB_CLS="
        echo "FB_DESC=已关闭 · 需手动点上方按钮切回 5G"
    fi

    if [ "$active" = "1" ]; then
        ssid=$(cat "$RUN/ssid" 2>/dev/null || echo "外部 Wi-Fi")
        band=$(cat "$RUN/band" 2>/dev/null || echo 5)
        link=""
        [ -n "$ifn" ] && link=$(iw dev "$ifn" link 2>/dev/null || true)
        if [ -n "$ifn" ] && wpa_cli -p "$RUN/wpa-ctrl" -i "$ifn" status 2>/dev/null | grep -q '^wpa_state=COMPLETED$' && printf '%s\n' "$link" | grep -q '^Connected to'; then
            conn=1
            info=$(iw dev "$ifn" info 2>/dev/null || true)
            rssi=$(printf '%s\n' "$link" | awk '/signal:/ {print int($2); exit}')
            [ -n "$rssi" ] || rssi=-75
            rxr=$(printf '%s\n' "$link" | awk '/rx bitrate:/ {printf "%.0f", $3; exit}')
            txr=$(printf '%s\n' "$link" | awk '/tx bitrate:/ {printf "%.0f", $3; exit}')
            ch=$(printf '%s\n' "$info" | awk '/channel / {print $2; exit}')
            wd=$(printf '%s\n' "$info" | awk -F'width: ' '/width:/ {split($2,a,","); print a[1]; exit}')
            txp=$(printf '%s\n' "$info" | awk '/txpower/ {printf "%.0f", $2; exit}')
            ip=$(cat "$RUN/source-ip" 2>/dev/null || sed -n '1p' "$RUN/lease" 2>/dev/null || echo "-")
            gw=$(sed -n '3p' "$RUN/lease" 2>/dev/null || echo "-")
            qual="良好"; pct=80; scls="q-relay"; st_txt="中继中"; st_cls="ok"
            if [ "$rssi" -ge -55 ]; then qual="极好"; pct=100; scls="q-relay"
            elif [ "$rssi" -ge -65 ]; then qual="良好"; pct=82; scls="q-relay"
            elif [ "$rssi" -ge -74 ]; then qual="一般"; pct=58; scls="q-warn"
            elif [ "$rssi" -ge -82 ]; then qual="较弱"; pct=32; scls="q-bad"; st_txt="信号弱"; st_cls="warn"
            else qual="极弱"; pct=12; scls="q-bad"; st_txt="信号极弱"; st_cls="bad"; fi

            echo "STATE=$st_txt"; echo "STATECLASS=$st_cls"
            echo "HEADLINE=$ssid"
            if [ "$band" = "5" ]; then echo "SUBLINE=5GHz 无线中继 · 点下方可随时切回 5G"; else echo "SUBLINE=2.4GHz 无线中继 · 点下方可随时切回 5G"; fi
            echo "IP=$ip"
            echo "SIG=${rssi} dBm"
            echo "QUAL=$qual"
            echo "SIG_PCT=$pct"
            echo "SIG_CLS=$scls"
            echo "RATE=↓${rxr:-0}M / ↑${txr:-0}M"
            echo "CHINFO=CH${ch:-?} · ${wd:-20M} · ${txp:-0}dBm"
            echo "IPGW=${ip} → ${gw}"
            echo "MAIN_ACT=act:x:stop"; echo "MAIN_CLS=svc-danger"; echo "MAIN_LBL=切回 5G 模式"
        else
            echo "STATE=信号已断"; echo "STATECLASS=bad"
            echo "HEADLINE=$ssid (失联)"
            echo "SUBLINE=上游信号归零/重连中 · 点下方立即切回 5G"
            echo "IP=-"; echo "SIG=无信号"; echo "QUAL=已断联"; echo "SIG_PCT=0"; echo "SIG_CLS=q-bad"
            echo "RATE=0M / 0M"; echo "CHINFO=-"; echo "IPGW=-"
            echo "MAIN_ACT=act:x:stop"; echo "MAIN_CLS=svc-danger"; echo "MAIN_LBL=立即切回 5G"
        fi
    else
        echo "STATE=5G 模式"; echo "STATECLASS=ok"
        echo "HEADLINE=5G 蜂窝直连"; echo "SUBLINE=双频 Wi-Fi 7 热点全开"
        echo "IP=-"; echo "SIG=-"; echo "QUAL=未中继"; echo "SIG_PCT=0"; echo "SIG_CLS=q-ok"
        echo "RATE=-"; echo "CHINFO=-"; echo "IPGW=-"
        echo "MAIN_ACT=act:x:stop"; echo "MAIN_CLS=svc-primary"; echo "MAIN_LBL=当前已为 5G"
    fi

    # 3. Saved profiles
    shtml=""
    for pf in "$PROFILES"/*.prof; do
        [ -f "$pf" ] || continue
        pid=$(basename "$pf" .prof)
        pb=$(sed -n '1p' "$pf" 2>/dev/null || echo 5)
        ps=$(html_esc "$(sed -n '2p' "$pf" 2>/dev/null)")
        [ -n "$ps" ] || continue
        shtml="${shtml}<a href=\"act:x:conn:${pid}\" class=\"svc-btn svc-wide\">连接 ${ps} (${pb}G)</a>"
    done
    [ -n "$shtml" ] || shtml="<div class=\"xnote\">暂无已保存 Wi-Fi，请点「选Wi-Fi」扫描添加。</div>"
    echo "SAVED_HTML=$shtml"

    # 4. Scan list pagination (5 per page)
    sel_s=$(cat "$SEL_SSID" 2>/dev/null || echo "未选择")
    sel_b=$(cat "$SEL_BAND" 2>/dev/null || echo "5")
    echo "SEL_SSID=$sel_s"
    echo "SEL_BAND=$sel_b"

    if [ ! -s "$SCAN_FILE" ]; then
        echo "SCAN_HTML=<div class=\"xnote\">点右上角「重新扫描」搜索附近 Wi-Fi。</div>"
        echo "PG_INFO=0/0"
    else
        total=$(wc -l < "$SCAN_FILE" | tr -d ' ')
        per=5
        pages=$(( (total + per - 1) / per ))
        [ "$pages" -ge 1 ] || pages=1
        pg=$(cat "$PAGE_FILE" 2>/dev/null || echo 1)
        [ "$pg" -ge 1 ] 2>/dev/null || pg=1
        [ "$pg" -le "$pages" ] || pg=$pages
        start=$(( (pg - 1) * per + 1 ))
        end=$(( pg * per ))
        echo "PG_INFO=${pg}/${pages}"
        scan_html=""
        idx=0
        while IFS="$(printf '\t')" read -r sig band sec ssid; do
            idx=$((idx + 1))
            [ "$idx" -ge "$start" ] && [ "$idx" -le "$end" ] || continue
            cls=""
            [ "$ssid" = "$sel_s" ] && [ "$band" = "$sel_b" ] && cls=" wn-sel"
            es=$(html_esc "$ssid")
            scan_html="${scan_html}<a href=\"act:x:pick:${idx}\" class=\"wn-btn${cls}\"><span class=\"wn-s\">${es}</span><span class=\"wn-m\">${band}GHz · ${sig} dBm · ${sec}</span></a>"
        done < "$SCAN_FILE"
        echo "SCAN_HTML=$scan_html"
    fi

    # 5. Keyboard & password display
    kb=$(cat "$KB_FILE" 2>/dev/null || echo "low")
    echo "KB_LOW=$([ "$kb" = "low" ] && echo seg-on || true)"
    echo "KB_UP=$([ "$kb" = "up" ] && echo seg-on || true)"
    echo "KB_NUM=$([ "$kb" = "num" ] && echo seg-on || true)"
    echo "KB_SYM=$([ "$kb" = "sym" ] && echo seg-on || true)"
    pwd_raw=$(cat "$PWD_FILE" 2>/dev/null || true)
    eye=$(cat "$EYE_FILE" 2>/dev/null || echo "1")
    if [ -z "$pwd_raw" ]; then
        echo "PWD_DISP=(留空=无密码，请点下方键盘输入)"
    elif [ "$eye" = "1" ]; then
        echo "PWD_DISP=$pwd_raw"
    else
        masked=$(printf '%s' "$pwd_raw" | sed 's/./*/g')
        echo "PWD_DISP=$masked (${#pwd_raw}位)"
    fi
    if [ "$eye" = "1" ]; then echo "EYE_LBL=隐藏密码"; else echo "EYE_LBL=明文显示"; fi
    echo "KB_HTML=$(render_kb)"
}

append_char() {
    cur=$(cat "$PWD_FILE" 2>/dev/null || true)
    [ "${#cur}" -lt 63 ] || return 0
    printf '%s%s' "$cur" "$1" > "$PWD_FILE"
    chmod 600 "$PWD_FILE"
}

case "${1:-status}" in
    status|refresh)
        emit_status
        ;;
    scan)
        do_scan
        cnt=$(wc -l < "$SCAN_FILE" 2>/dev/null | tr -d ' ')
        echo "扫描完成：发现 ${cnt:-0} 个 Wi-Fi"
        ;;
    pg:prev)
        pg=$(cat "$PAGE_FILE" 2>/dev/null || echo 1)
        [ "$pg" -gt 1 ] && pg=$((pg - 1))
        echo "$pg" > "$PAGE_FILE"
        echo "第 $pg 页"
        ;;
    pg:next)
        pg=$(cat "$PAGE_FILE" 2>/dev/null || echo 1)
        total=$(wc -l < "$SCAN_FILE" 2>/dev/null | tr -d ' ')
        pages=$(( (${total:-0} + 4) / 5 ))
        [ "$pg" -lt "$pages" ] && pg=$((pg + 1))
        echo "$pg" > "$PAGE_FILE"
        echo "第 $pg 页"
        ;;
    pick:*)
        idx="${1#pick:}"
        line=$(sed -n "${idx}p" "$SCAN_FILE" 2>/dev/null || true)
        if [ -n "$line" ]; then
            band=$(printf '%s' "$line" | cut -f2)
            sec=$(printf '%s' "$line" | cut -f3)
            ssid=$(printf '%s' "$line" | cut -f4)
            printf '%s' "$ssid" > "$SEL_SSID"
            printf '%s' "$band" > "$SEL_BAND"
            printf '%s' "$sec" > "$SEL_SEC"
            echo "已选 ${ssid} (${band}G)，请点「输密码」"
        else
            echo "请先重新扫描"
        fi
        ;;
    kb:*)
        echo "${1#kb:}" > "$KB_FILE"
        echo "已切换键盘"
        ;;
    c:*)
        append_char "${1#c:}"
        echo "已输入"
        ;;
    s:*)
        case "${1#s:}" in
            hyp) append_char "-" ;;
            und) append_char "_" ;;
            dot) append_char "." ;;
            com) append_char "," ;;
            at)  append_char "@" ;;
            excl) append_char "!" ;;
            hash) append_char "#" ;;
            dlr) append_char '$' ;;
            pct) append_char "%" ;;
            car) append_char "^" ;;
            amp) append_char "&" ;;
            ast) append_char "*" ;;
            lp)  append_char "(" ;;
            rp)  append_char ")" ;;
            pls) append_char "+" ;;
            eq)  append_char "=" ;;
            col) append_char ":" ;;
            sc)  append_char ";" ;;
            qm)  append_char "?" ;;
            sl)  append_char "/" ;;
            til) append_char "~" ;;
            sp)  append_char " " ;;
        esac
        echo "已输入符号"
        ;;
    bksp)
        cur=$(cat "$PWD_FILE" 2>/dev/null || true)
        if [ -n "$cur" ]; then
            printf '%s' "${cur%?}" > "$PWD_FILE"
        fi
        echo "已退格"
        ;;
    clr)
        : > "$PWD_FILE"
        echo "已清空密码"
        ;;
    eye)
        eye=$(cat "$EYE_FILE" 2>/dev/null || echo "1")
        if [ "$eye" = "1" ]; then echo "0" > "$EYE_FILE"; echo "已隐藏密码"; else echo "1" > "$EYE_FILE"; echo "已显示明文"; fi
        ;;
    go)
        ssid=$(cat "$SEL_SSID" 2>/dev/null || true)
        band=$(cat "$SEL_BAND" 2>/dev/null || echo "5")
        psk=$(cat "$PWD_FILE" 2>/dev/null || true)
        if [ -z "$ssid" ] || [ "$ssid" = "未选择" ]; then
            echo "请先在「选Wi-Fi」中选择目标网络"
        elif out=$(sh "$RELAY" connect "$band" "$ssid" "$psk" 2>&1); then
            : > "$PWD_FILE"
            echo "连接成功！已中继 $ssid"
        else
            echo "连接失败：$(printf '%s' "$out" | head -n 1)"
        fi
        ;;
    stop)
        sh "$RELAY" disconnect >/dev/null 2>&1 || true
        echo "已切回 5G 模式，双频热点已恢复"
        ;;
    autofb)
        if [ -f /data/plugins/wifi-relay/no_autofallback ]; then
            rm -f /data/plugins/wifi-relay/no_autofallback
            echo "已开启失联自动切回 5G（断联 30 秒自动恢复）"
        else
            touch /data/plugins/wifi-relay/no_autofallback
            echo "已关闭失联自动切回 5G（仅手动切换）"
        fi
        ;;
    conn:*)
        id="${1#conn:}"
        if out=$(sh "$RELAY" connect_saved "$id" 2>&1); then
            echo "重连成功！"
        else
            echo "重连失败：$(printf '%s' "$out" | head -n 1)"
        fi
        ;;
    *)
        echo "未知指令"
        ;;
esac
