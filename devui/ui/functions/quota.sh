#!/bin/sh
Q="/data/plugins/quota/quota.sh"
emit_status() {
    sh "$Q" tick 0 >/dev/null 2>&1 || true
    LIMIT_GB=200; RESET_DAY=1; WARN_PCT=80; AUTO_CUTOFF=1; CUTOFF_ACTIVE=0; ALERT_LEVEL=0; LAST_ALERT="无"
    PCT=0; USED_GB=0.00; REM_GB=200.00; SAVED_GB=0.00; CYCLE_KEY="-"; SYNC_NOTE="未同步"
    SIM_PHONE="未写入"; SIM_OPER="移动网络"; SIM_SLOT=1; ICCID_TAIL="----"
    BALANCE_DISP="未同步"; MONTHLY_FEE=0; AUTO_SYNC=1; NEXT_BILL_DAYS=0; NEXT_BILL_DATE="-"
    # shellcheck disable=SC1091
    [ -f /tmp/u60-quota.state ] && . /tmp/u60-quota.state
    sc="ok"; bc="q-ok"; pct_badge="${PCT}%"
    if [ "$CUTOFF_ACTIVE" = "1" ]; then
        sc="bad"; bc="q-bad"; pct_badge="已断流"
    elif [ "$ALERT_LEVEL" -ge 2 ] 2>/dev/null || [ "$PCT" -ge 95 ] 2>/dev/null; then
        sc="bad"; bc="q-bad"
    elif [ "$ALERT_LEVEL" -ge 1 ] 2>/dev/null || [ "$PCT" -ge "$WARN_PCT" ] 2>/dev/null; then
        sc="warn"; bc="q-warn"
    fi
    echo "INTERVAL=10"
    echo "OPER=$SIM_OPER"
    echo "PHONE=$SIM_PHONE"
    echo "SLOT=$SIM_SLOT"
    echo "ICCID=$ICCID_TAIL"
    echo "BAL=$BALANCE_DISP"
    echo "FEE=$MONTHLY_FEE"
    echo "NBDAYS=$NEXT_BILL_DAYS"
    echo "NBDATE=$NEXT_BILL_DATE"
    echo "LIMIT=$LIMIT_GB"
    echo "RDAY=$RESET_DAY"
    echo "WARN=$WARN_PCT"
    echo "LAST_ALERT=${LAST_ALERT:-无}"
    echo "PCT=$PCT"
    echo "PCT_BADGE=$pct_badge"
    echo "USED=$USED_GB"
    echo "REM=$REM_GB"
    echo "SAVED=$SAVED_GB"
    echo "CYCLE=$CYCLE_KEY"
    echo "SYNC_NOTE=$SYNC_NOTE"
    echo "STATECLASS=$sc"
    echo "BARCLS=$bc"
    if [ "$CUTOFF_ACTIVE" = "1" ]; then
        echo "CUT_STATE=已掐断（中继与短信正常）"
        echo "CUT_ACT=restorenow"
        echo "CUT_BTN=手动恢复蜂窝上网"
        echo "CUT_BTNCLS=svc-primary"
    else
        echo "CUT_STATE=正常通网"
        echo "CUT_ACT=cutoffnow"
        echo "CUT_BTN=手动立即掐断蜂窝流量"
        echo "CUT_BTNCLS=svc-danger"
    fi
    if [ "$AUTO_CUTOFF" = "1" ]; then
        echo "AUTOCUT_CLS=on"
        echo "AUTOCUT_DESC=已开启 · 剩余 0GB 时自动断流防超额"
    else
        echo "AUTOCUT_CLS=off"
        echo "AUTOCUT_DESC=已关闭 · 仅预警提醒不自动断流"
    fi
    if [ "$AUTO_SYNC" = "1" ]; then
        echo "AUTO_CLS=on"
        echo "AUTO_DESC=已开启 · 扣费日自动清零并恢复上网"
    else
        echo "AUTO_CLS=off"
        echo "AUTO_DESC=已关闭 · 仅手动校准"
    fi
    for w in 70 80 90 95; do
        [ "$WARN_PCT" = "$w" ] && echo "W${w}=on" || echo "W${w}="
    done
    for g in 100 200 230 300 500; do
        [ "$LIMIT_GB" = "$g" ] && echo "L${g}=on" || echo "L${g}="
    done
    for d in 1 5 10 15 25; do
        [ "$RESET_DAY" = "$d" ] && echo "D${d}=on" || echo "D${d}="
    done
}

case "${1:-status}" in
    status)       emit_status ;;
    sync)         sh "$Q" sync-carrier ;;
    autosync)     sh "$Q" toggle-autosync ;;
    cutofftoggle) sh "$Q" toggle-cutoff ;;
    cutoffnow)    sh "$Q" cutoff-now ;;
    restorenow)   sh "$Q" restore-now ;;
    warn70)       sh "$Q" set-warn 70 ;;
    warn80)       sh "$Q" set-warn 80 ;;
    warn90)       sh "$Q" set-warn 90 ;;
    warn95)       sh "$Q" set-warn 95 ;;
    lim100)       sh "$Q" set-limit 100 ;;
    lim200)       sh "$Q" set-limit 200 ;;
    lim230)       sh "$Q" set-limit 230 ;;
    lim300)       sh "$Q" set-limit 300 ;;
    lim500)       sh "$Q" set-limit 500 ;;
    day1)         sh "$Q" set-reset 1 ;;
    day5)         sh "$Q" set-reset 5 ;;
    day10)        sh "$Q" set-reset 10 ;;
    day15)        sh "$Q" set-reset 15 ;;
    day25)        sh "$Q" set-reset 25 ;;
    sub5)         sh "$Q" add-used -5 ;;
    sub1)         sh "$Q" add-used -1 ;;
    add1)         sh "$Q" add-used 1 ;;
    add5)         sh "$Q" add-used 5 ;;
    add10)        sh "$Q" add-used 10 ;;
    reset)        sh "$Q" reset-month ;;
esac
