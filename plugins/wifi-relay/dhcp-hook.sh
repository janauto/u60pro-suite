#!/bin/sh
RUN=/tmp/u60-relay
mkdir -p "$RUN"
case "${1:-}" in
    deconfig|nak)
        rm -f "$RUN/lease"
        ;;
    bound|renew)
        [ -n "${ip:-}" ] && [ -n "${subnet:-}" ] && [ -n "${router:-}" ] || exit 0
        gw="${router%% *}"
        dns1="${dns%% *}"
        [ -n "$dns1" ] || dns1="223.5.5.5"
        prefix=$(awk -v m="$subnet" '
            function num(s, p,n,i){split(s,p,".");n=0;for(i=1;i<=4;i++)n=n*256+p[i];return n}
            BEGIN {mask=num(m); p=0; bit=2147483648; for(i=0;i<32;i++){if(int(mask/bit)%2)p++; bit/=2} print p}
        ')
        printf '%s\n%s\n%s\n%s\n' "$ip" "$prefix" "$gw" "$dns1" > "$RUN/lease.new"
        mv -f "$RUN/lease.new" "$RUN/lease"
        ;;
esac
