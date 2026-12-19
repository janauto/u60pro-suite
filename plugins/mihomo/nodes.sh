#!/bin/sh
# U60 Pro Mihomo Front-Hop Node Selector & Concurrent Delay Tester
# Operates against local Mihomo REST API (127.0.0.1:9091), zero external deps.
set -u

BASE="/data/plugins/mihomo"
API="http://127.0.0.1:9091"
PIDFILE="/var/run/u60pro-mihomo.pid"
DELAY_TSV="/tmp/u60-mihomo-delays.tsv"
DELAY_TS="/tmp/u60-mihomo-delays.ts"
RES_DELAY="/tmp/u60-mihomo-res-delay"
LIST_TSV="/tmp/u60-mihomo-nodes.tsv"
TMP_DIR="/tmp/_mn.$$"
mkdir -p "$TMP_DIR"
trap 'rm -rf "$TMP_DIR"' EXIT

# Fixed UTF-8 URL-encoded group/proxy names
ENC_FRONT="%E2%9C%88%EF%B8%8F%20%E5%89%8D%E7%BD%AE%E4%B8%AD%E8%BD%AC"
ENC_AUTO="%E2%9A%A1%20%E8%87%AA%E5%8A%A8%E6%B5%8B%E9%80%9F"
ENC_NORMAL="%F0%9F%8C%8D%20%E6%99%AE%E9%80%9A%E4%BB%A3%E7%90%86"
ENC_RES="%F0%9F%8F%A0%20%E9%9D%99%E6%80%81IP%E5%8F%B0%E6%B9%BE"
NAME_FRONT="✈️ 前置中转"
NAME_AUTO="⚡ 自动测速"

is_running() {
    [ -s "$PIDFILE" ] || return 1
    pid=$(cat "$PIDFILE" 2>/dev/null || true)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

json_esc() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\r\n' '  '
}

# Read ordered list of airport nodes (from live Mihomo group, or fallback to config yaml)
fetch_front_info() {
    FRONT_NOW=""
    AUTO_NOW=""
    TMP_F="$TMP_DIR/front.json"
    TMP_A="$TMP_DIR/auto.json"
    TMP_ALL="$TMP_DIR/all.txt"
    : > "$TMP_ALL"

    if is_running && curl -fsS -m 2 "$API/proxies/$ENC_FRONT" -o "$TMP_F" 2>/dev/null; then
        FRONT_NOW=$(jsonfilter -i "$TMP_F" -e '@.now' 2>/dev/null || true)
        jsonfilter -i "$TMP_F" -e '@.all[*]' 2>/dev/null > "$TMP_ALL" || true
        if curl -fsS -m 2 "$API/proxies/$ENC_AUTO" -o "$TMP_A" 2>/dev/null; then
            AUTO_NOW=$(jsonfilter -i "$TMP_A" -e '@.now' 2>/dev/null || true)
        fi
    else
        printf '%s\n' "$NAME_AUTO" > "$TMP_ALL"
        awk '
        /^  - name: "⚡ 自动测速"/ { in_g=1; next }
        in_g && /^  - name:/ { in_g=0 }
        in_g && /^      - '\''/ {
            s=$0; sub(/^      - '\''/, "", s); sub(/'\''$/, "", s); gsub(/'\'''\''/, "'\''", s); print s
        }
        ' "$BASE/config_residential.yaml" 2>/dev/null >> "$TMP_ALL"
    fi
    rm -f "$TMP_F" "$TMP_A"
}

# Build sorted LIST_TSV: "name\tdelay_ms\tselected(0/1)"
# delay_ms: >0 real ms, 0 untested, -1 timeout
build_node_table() {
    fetch_front_info
    awk -F'\t' -v dfile="$DELAY_TSV" -v fnow="$FRONT_NOW" -v anow="$AUTO_NOW" -v nauto="$NAME_AUTO" '
    BEGIN {
        while ((getline line < dfile) > 0) {
            tab = index(line, "\t")
            if (tab > 1) {
                k = substr(line, 1, tab - 1)
                v = substr(line, tab + 1) + 0
                d[k] = v
                has_d[k] = 1
            }
        }
        close(dfile)
    }
    {
        name = $0
        if (name == "") next
        if (seen[name]++) next
        order[++n] = name
    }
    END {
        # Always keep "⚡ 自动测速" at index 1
        for (i = 1; i <= n; i++) {
            nm = order[i]
            if (nm == fnow) sel = 1; else sel = 0
            if (nm == nauto) {
                if (anow != "" && has_d[anow]) ad = d[anow]; else ad = 0
                printf "0\t%06d\t%s\t%d\t%d\n", 0, nm, ad, sel
            } else {
                if (has_d[nm]) ms = d[nm]; else ms = 0
                if (ms > 0)      { grp = 1; key = ms }
                else if (ms == 0){ grp = 2; key = i }
                else             { grp = 3; key = i }
                printf "%d\t%06d\t%s\t%d\t%d\n", grp, key, nm, ms, sel
            }
        }
    }
    ' "$TMP_DIR/all.txt" 2>/dev/null | sort -t"$(printf '\t')" -k1,1n -k2,2n | cut -f3- > "$LIST_TSV.$$.tmp"
    mv -f "$LIST_TSV.$$.tmp" "$LIST_TSV"
}

do_test_delays() {
    if ! is_running; then
        echo "代理未启动，请先开启「静态住宅 IP」或「前置机场」模式" >&2
        return 1
    fi
    fetch_front_info
    TMP_D="$TMP_DIR/delay.json"
    TMP_RD="$TMP_DIR/res_delay.json"
    # Concurrent group delay test on ⚡ 自动测速 (tests every airport node in parallel!)
    curl -fsS -m 12 "$API/group/$ENC_AUTO/delay?url=http%3A%2F%2Fwww.gstatic.com%2Fgenerate_204&timeout=4500" -o "$TMP_D" 2>/dev/null || echo "{}" > "$TMP_D"
    # Also test chained static residential IP delay (best-effort)
    rm -f "$TMP_RD"
    if curl -fsS -m 6 "$API/proxies/$ENC_RES/delay?url=http%3A%2F%2Fwww.gstatic.com%2Fgenerate_204&timeout=4500" -o "$TMP_RD" 2>/dev/null; then
        rd=$(jsonfilter -i "$TMP_RD" -e '@.delay' 2>/dev/null || echo 0)
        printf '%s\n' "${rd:-0}" > "$RES_DELAY"
    else
        echo "-1" > "$RES_DELAY"
    fi
    rm -f "$TMP_RD"

    # Parse flat JSON {"node1":42,"node2":118,...} safely in awk
    awk -v allfile="$TMP_DIR/all.txt" -v nauto="$NAME_AUTO" '
    BEGIN {
        while ((getline line < allfile) > 0) {
            if (line != "" && line != nauto) {
                nodes[++nn] = line
            }
        }
        close(allfile)
    }
    { buf = buf $0 }
    END {
        # Parse "key":number pairs from Mihomo flat delay JSON
        s = buf
        while (match(s, /"([^"\\]|\\.)*"[[:space:]]*:[[:space:]]*[0-9]+/)) {
            pair = substr(s, RSTART, RLENGTH)
            s = substr(s, RSTART + RLENGTH)
            # Split at last colon
            pos = length(pair)
            while (pos > 0 && substr(pair, pos, 1) != ":") pos--
            k = substr(pair, 1, pos - 1)
            v = substr(pair, pos + 1)
            sub(/^[[:space:]]*"/, "", k)
            sub(/"[[:space:]]*$/, "", k)
            gsub(/\\"/, "\"", k)
            gsub(/\\\\/, "\\", k)
            gsub(/[^0-9]/, "", v)
            if (k != "" && v != "") delay[k] = v + 0
        }
        for (i = 1; i <= nn; i++) {
            nm = nodes[i]
            if (nm in delay && delay[nm] > 0) printf "%s\t%d\n", nm, delay[nm]
            else printf "%s\t-1\n", nm
        }
    }
    ' "$TMP_D" > "$DELAY_TSV.$$.tmp"
    mv -f "$DELAY_TSV.$$.tmp" "$DELAY_TSV"
    date '+%H:%M:%S' > "$DELAY_TS"

    build_node_table
    ok_cnt=$(awk -F'\t' '$2 > 0 {c++} END{print c+0}' "$DELAY_TSV" 2>/dev/null)
    tot_cnt=$(wc -l < "$DELAY_TSV" 2>/dev/null | tr -d ' ')
    best_line=$(awk -F'\t' '$2 > 0 {print $2 "\t" $1}' "$DELAY_TSV" | sort -n | head -n 1)
    if [ -n "$best_line" ]; then
        b_ms=$(printf '%s' "$best_line" | cut -f1)
        b_nm=$(printf '%s' "$best_line" | cut -f2)
        echo "测速完成：${ok_cnt}/${tot_cnt} 可用 · 最快 ${b_nm} (${b_ms}ms)"
    else
        echo "测速完成：${ok_cnt}/${tot_cnt} 可用，请检查当前网络"
    fi
}

do_select_node() {
    target="$1"
    [ -n "$target" ] || { echo "节点名称为空" >&2; return 1; }
    if ! is_running; then
        echo "代理未启动，请先开启科学上网模式" >&2
        return 1
    fi
    esc=$(json_esc "$target")
    code=$(curl -sS -m 3 -o /dev/null -w '%{http_code}' -X PUT "$API/proxies/$ENC_FRONT" \
        -H 'Content-Type: application/json' -d "{\"name\":\"$esc\"}" 2>/dev/null || echo 000)
    if [ "$code" != "204" ] && [ "$code" != "200" ]; then
        echo "切换失败 (HTTP $code): $target" >&2
        return 1
    fi
    # Ensure 🌍 普通代理 also follows ✈️ 前置中转 so Airport Direct mode uses the same front-hop selection!
    curl -sS -m 2 -o /dev/null -X PUT "$API/proxies/$ENC_NORMAL" \
        -H 'Content-Type: application/json' -d "{\"name\":\"$(json_esc "$NAME_FRONT")\"}" >/dev/null 2>&1 || true
    build_node_table
    echo "前置中转已切换为：${target}"
}

emit_json() {
    touch "$DELAY_TSV"
    build_node_table
    run="false"
    is_running && run="true"
    ts=$(cat "$DELAY_TS" 2>/dev/null || echo "")
    rd=$(cat "$RES_DELAY" 2>/dev/null || echo "0")
    printf '{"ok":true,"running":%s,"current":"%s","auto_now":"%s","res_delay":%s,"tested_at":"%s","nodes":[' \
        "$run" "$(json_esc "$FRONT_NOW")" "$(json_esc "$AUTO_NOW")" "${rd:-0}" "$(json_esc "$ts")"
    first=1
    idx=0
    while IFS="$(printf '\t')" read -r nm ms sel; do
        [ -n "$nm" ] || continue
        idx=$((idx + 1))
        [ "$first" = "1" ] && first=0 || printf ','
        printf '{"idx":%d,"name":"%s","delay":%s,"selected":%s}' \
            "$idx" "$(json_esc "$nm")" "${ms:-0}" "$( [ "$sel" = "1" ] && echo true || echo false )"
    done < "$LIST_TSV"
    printf ']}\n'
}

case "${1:-json}" in
    json)
        emit_json
        ;;
    tsv)
        touch "$DELAY_TSV"
        build_node_table
        printf 'CURRENT\t%s\nAUTO_NOW\t%s\nTESTED_AT\t%s\nRES_DELAY\t%s\n' \
            "$FRONT_NOW" "$AUTO_NOW" "$(cat "$DELAY_TS" 2>/dev/null || echo '未测速')" "$(cat "$RES_DELAY" 2>/dev/null || echo 0)"
        cat "$LIST_TSV"
        ;;
    test)
        do_test_delays
        ;;
    select)
        do_select_node "${2:-}"
        ;;
    select-idx)
        idx="${2:-1}"
        [ -s "$LIST_TSV" ] || { touch "$DELAY_TSV"; build_node_table; }
        nm=$(sed -n "${idx}p" "$LIST_TSV" | cut -f1)
        do_select_node "$nm"
        ;;
    *)
        echo "Usage: $0 {json|tsv|test|select <name>|select-idx <n>}" >&2
        exit 2
        ;;
esac
