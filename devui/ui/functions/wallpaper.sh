#!/bin/sh
# U60 Pro Zero-Overhead Phone-Style Theme & Photo Wallpaper Manager
# Supports: independent Lockscreen / Home / Both selection, custom photo library, seamless ambient blend.
set -u

APP="/data/plugins/u60pro-devui"
WDIR="$APP/wallpapers"
CAT="$WDIR/catalog.tsv"
WP="$APP/wallpaper.jpg"
WP_LOCK="$APP/wallpaper_lock.jpg"
WP_HOME="$APP/wallpaper_home.jpg"
WCONF="$APP/wallpaper.conf"
LOCK_NAME_F="$APP/.wp_lock_name"
HOME_NAME_F="$APP/.wp_home_name"
TGT_FILE="/tmp/u60-wp-target"
PAGE_FILE="/tmp/u60-wp-page"

mkdir -p "$WDIR"

html_esc() {
    printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g'
}

ensure_catalog() {
    # Clean any accidental macOS AppleDouble files
    rm -f "$WDIR"/._* 2>/dev/null || true
    if [ ! -s "$CAT" ]; then
        cat > "$CAT" <<'EOF'
sunflower	00-vangogh-sunflower.jpg	梵高·白日向日葵	默认艺术	0
deepseek	00-deepseek-fishgirl.jpg	DeepSeek 大肥鱼娘	二次元萌	0
bubuyier	00-bubu-yier.jpg	布布与一二	温馨情侣	0
wp1	01-iphone4-rain.jpg	经典 iPhone 4 水滴	复古经典	0
wp2	02-aurora-ocean.jpg	苹果极光深海	通透蓝	0
wp3	03-emerald-forest.jpg	森林翠夜极光	护眼绿	0
wp4	04-titanium-sunset.jpg	钛金落日流光	暖金紫	0
wp5	05-cosmic-violet.jpg	星云深紫幻境	梦幻紫	0
EOF
    fi
}

read_conf() {
    GLASS=82; DIM=8; TINT=4; BLUR=72; LIVE=2; SCOPE="both"
    if [ -f "$WCONF" ]; then
        v=$(awk -F= '/^glass=/{print $2; exit}' "$WCONF" 2>/dev/null); [ -n "$v" ] && GLASS="$v"
        v=$(awk -F= '/^dim=/{print $2; exit}' "$WCONF" 2>/dev/null);   [ -n "$v" ] && DIM="$v"
        v=$(awk -F= '/^tint=/{print $2; exit}' "$WCONF" 2>/dev/null);  [ -n "$v" ] && TINT="$v"
        v=$(awk -F= '/^blur=/{print $2; exit}' "$WCONF" 2>/dev/null);  [ -n "$v" ] && BLUR="$v"
        v=$(awk -F= '/^live=/{print $2; exit}' "$WCONF" 2>/dev/null);  [ -n "$v" ] && LIVE="$v"
        v=$(awk -F= '/^scope=/{print $2; exit}' "$WCONF" 2>/dev/null); [ -n "$v" ] && SCOPE="$v"
    fi
}

write_conf() {
    printf 'glass=%s\ndim=%s\ntint=%s\nblur=%s\nlive=%s\nscope=%s\n' \
        "$GLASS" "$DIM" "$TINT" "$BLUR" "$LIVE" "$SCOPE" > "$WCONF.tmp"
    mv -f "$WCONF.tmp" "$WCONF"
}

recompute_scope() {
    has_l=0; has_h=0
    [ -f "$WP_LOCK" ] && has_l=1
    [ -f "$WP_HOME" ] && has_h=1
    if [ "$has_l" = "1" ] && [ "$has_h" = "1" ]; then
        if cmp -s "$WP_LOCK" "$WP_HOME" 2>/dev/null; then
            cp -f "$WP_LOCK" "$WP.tmp" && mv -f "$WP.tmp" "$WP"
            SCOPE="both"
        else
            SCOPE="split"
        fi
    elif [ "$has_l" = "1" ]; then
        rm -f "$WP"
        SCOPE="lock"
    elif [ "$has_h" = "1" ]; then
        rm -f "$WP"
        SCOPE="home"
    else
        rm -f "$WP"
        SCOPE="both"
    fi
    write_conf
}

apply_by_id() {
    ensure_catalog
    wid="$1"
    target="${2:-both}"
    row=$(awk -F'\t' -v id="$wid" '$1==id {print; exit}' "$CAT")
    [ -n "$row" ] || { echo "未找到壁纸: $wid"; return 1; }
    fn=$(printf '%s' "$row" | cut -f2)
    nm=$(printf '%s' "$row" | cut -f3)
    src="$WDIR/$fn"
    [ -f "$src" ] || { echo "壁纸文件不存在: $fn"; return 1; }

    read_conf
    case "$target" in
        lock)
            cp -f "$src" "$WP_LOCK.tmp" && mv -f "$WP_LOCK.tmp" "$WP_LOCK"
            printf '%s\n' "$nm" > "$LOCK_NAME_F"
            recompute_scope
            echo "已设为锁屏壁纸：$nm"
            ;;
        home)
            cp -f "$src" "$WP_HOME.tmp" && mv -f "$WP_HOME.tmp" "$WP_HOME"
            printf '%s\n' "$nm" > "$HOME_NAME_F"
            recompute_scope
            echo "已设为桌面主题：$nm"
            ;;
        *)
            cp -f "$src" "$WP.tmp" && mv -f "$WP.tmp" "$WP"
            cp -f "$src" "$WP_LOCK.tmp" && mv -f "$WP_LOCK.tmp" "$WP_LOCK"
            cp -f "$src" "$WP_HOME.tmp" && mv -f "$WP_HOME.tmp" "$WP_HOME"
            printf '%s\n' "$nm" > "$LOCK_NAME_F"
            printf '%s\n' "$nm" > "$HOME_NAME_F"
            printf '%s\n' "$nm" > "$APP/.wallpaper_name"
            SCOPE="both"
            write_conf
            echo "已应用到锁屏+桌面：$nm"
            ;;
    esac
}

clear_target() {
    target="${1:-both}"
    read_conf
    case "$target" in
        lock)
            rm -f "$WP_LOCK" "$LOCK_NAME_F"
            recompute_scope
            echo "已关闭锁屏壁纸"
            ;;
        home)
            rm -f "$WP_HOME" "$HOME_NAME_F"
            recompute_scope
            echo "已关闭桌面壁纸"
            ;;
        *)
            rm -f "$WP" "$WP_LOCK" "$WP_HOME" "$LOCK_NAME_F" "$HOME_NAME_F" "$APP/.wallpaper_name"
            SCOPE="both"
            write_conf
            echo "已关闭全部壁纸（纯净主题）"
            ;;
    esac
}

apply_style_preset() {
    read_conf
    GLASS="$1"; DIM="$2"; TINT="$3"; BLUR="$4"
    write_conf
    echo "融合风格已切换：$5"
}

emit_status() {
    ensure_catalog
    read_conf
    tgt=$(cat "$TGT_FILE" 2>/dev/null || echo "both")
    case "$tgt" in lock|home|both) ;; *) tgt="both" ;; esac

    lnm="未启用"; [ -f "$WP_LOCK" ] && lnm=$(cat "$LOCK_NAME_F" 2>/dev/null || echo "自定义")
    hnm="未启用"; [ -f "$WP_HOME" ] && hnm=$(cat "$HOME_NAME_F" 2>/dev/null || echo "自定义")
    if [ ! -f "$WP_LOCK" ] && [ ! -f "$WP_HOME" ] && [ -f "$WP" ]; then
        lnm=$(cat "$APP/.wallpaper_name" 2>/dev/null || echo "自定义")
        hnm="$lnm"
    fi

    sc_lbl="未启用"; st_cls="muted"; head_nm="纯净主题模式"
    if [ "$SCOPE" = "both" ] && [ -f "$WP" ]; then
        sc_lbl="锁屏+桌面"; st_cls="ok"; head_nm="$lnm"
    elif [ "$SCOPE" = "split" ]; then
        sc_lbl="双壁纸"; st_cls="ok"; head_nm="锁屏/桌面独立"
    elif [ "$SCOPE" = "lock" ] && [ -f "$WP_LOCK" ]; then
        sc_lbl="仅锁屏"; st_cls="ok"; head_nm="$lnm"
    elif [ "$SCOPE" = "home" ] && [ -f "$WP_HOME" ]; then
        sc_lbl="仅桌面"; st_cls="ok"; head_nm="$hnm"
    fi

    tname="夜蓝"
    case "$TINT" in
        1) tname="石墨" ;;
        2) tname="白雾" ;;
        3) tname="主题色" ;;
        4) tname="无缝融合" ;;
    esac

    echo "INTERVAL=60"
    echo "STATECLASS=$st_cls"
    echo "SCOPE_LBL=$sc_lbl"
    echo "HEADLINE=$head_nm"
    echo "LOCK_NAME=$lnm"
    echo "HOME_NAME=$hnm"
    echo "GLASS=$GLASS"; echo "DIM=$DIM"; echo "BLUR=$BLUR"; echo "TINT_NAME=$tname"
    echo "TB=$( [ "$tgt" = "both" ] && echo on )"
    echo "TL=$( [ "$tgt" = "lock" ] && echo on )"
    echo "TH=$( [ "$tgt" = "home" ] && echo on )"
    echo "GS=$( [ "$TINT" = "4" ] && [ "$GLASS" = "82" ] && echo on )"
    echo "GC=$( [ "$GLASS" -ge 88 ] 2>/dev/null && echo on )"
    echo "GF=$( [ "$BLUR" -ge 82 ] 2>/dev/null && [ "$TINT" = "4" ] && echo on )"
    echo "GD=$( [ "$DIM" -ge 35 ] 2>/dev/null && echo on )"

    # Full scrollable photo list with live 44x66 rounded thumbnail previews (NO pagination!)
    total=$(awk -F'\t' 'NF>=3{c++}END{print c+0}' "$CAT" 2>/dev/null)
    echo "TOTAL=$total"

    whtml=""
    while IFS="$(printf '\t')" read -r wid fn nm tag isc; do
        [ -n "$wid" ] || continue
        [ -f "$WDIR/$fn" ] || continue
        cls=""
        bcls="wpbadge"
        blbl="选用 ›"
        if [ "$nm" = "$lnm" ] && [ "$nm" = "$hnm" ]; then
            cls=" sel"; bcls="wpbadge both"; blbl="锁屏+桌面"
        elif [ "$nm" = "$lnm" ]; then
            cls=" sel"; bcls="wpbadge lock"; blbl="锁屏中"
        elif [ "$nm" = "$hnm" ]; then
            cls=" sel"; bcls="wpbadge home"; blbl="桌面中"
        fi
        enm=$(html_esc "$nm")
        etg=$(html_esc "$tag")
        efn=$(html_esc "$fn")
        whtml="${whtml}<a href=\"act:x:pick:${wid}\" class=\"wprow${cls}\"><span class=\"wptd-img\"><span class=\"wpth\" style=\"background-image:url(wpthumb:${efn})\"></span></span><span class=\"wptd-txt\"><span class=\"wpn\">${enm}</span><span class=\"wpt\">${etg}</span></span><span class=\"wptd-st\"><span class=\"${bcls}\">${blbl}</span></span></a>"
    done < "$CAT"
    echo "WP_HTML=$whtml"
}

case "${1:-status}" in
    status)      emit_status ;;
    tgt:both)    echo "both" > "$TGT_FILE"; echo "目标已设：锁屏+桌面都应用" ;;
    tgt:lock)    echo "lock" > "$TGT_FILE"; echo "目标已设：仅应用到锁屏" ;;
    tgt:home)    echo "home" > "$TGT_FILE"; echo "目标已设：仅应用到桌面主题" ;;
    pick:*)
        wid="${1#pick:}"
        tgt=$(cat "$TGT_FILE" 2>/dev/null || echo "both")
        apply_by_id "$wid" "$tgt"
        ;;
    apply)
        # CLI entry for Web extras.cgi: apply <id> <both|lock|home>
        apply_by_id "${2:-sunflower}" "${3:-both}"
        ;;
    clear)
        clear_target "${2:-both}"
        ;;
    wpoff)
        tgt=$(cat "$TGT_FILE" 2>/dev/null || echo "both")
        clear_target "$tgt"
        ;;
    gseam)  apply_style_preset 82 8 4 72 "无缝融合（高透柔雾）" ;;
    gclear) apply_style_preset 90 4 4 55 "通透原画" ;;
    gfrost) apply_style_preset 76 12 4 88 "极柔磨砂" ;;
    gdark)  apply_style_preset 45 38 1 70 "深邃护眼" ;;
    pg:prev)
        pg=$(cat "$PAGE_FILE" 2>/dev/null || echo 1)
        pg=$((pg - 1)); [ "$pg" -lt 1 ] && pg=1
        echo "$pg" > "$PAGE_FILE"
        ;;
    pg:next)
        pg=$(cat "$PAGE_FILE" 2>/dev/null || echo 1)
        echo "$((pg + 1))" > "$PAGE_FILE"
        ;;
esac
