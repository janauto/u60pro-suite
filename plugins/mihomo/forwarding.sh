#!/bin/sh
# Safe LAN <-> Mihomo TUN (mihomo0) forwarding + DNS redirect (:53 -> :1053)
# Removes every inserted rule completely on stop so stock direct networking is untouched.
set -eu
active=false
if [ "${1:-sync}" != "stop" ] && ip link show mihomo0 >/dev/null 2>&1; then
    active=true
fi

for fw in iptables ip6tables; do
    command -v "$fw" >/dev/null 2>&1 || continue
    if [ "$active" = true ]; then
        "$fw" -C FORWARD -i br-lan -o mihomo0 -j ACCEPT 2>/dev/null || "$fw" -I FORWARD 1 -i br-lan -o mihomo0 -j ACCEPT
        "$fw" -C FORWARD -i mihomo0 -o br-lan -j ACCEPT 2>/dev/null || "$fw" -I FORWARD 1 -i mihomo0 -o br-lan -j ACCEPT
        "$fw" -C INPUT -i mihomo0 -j ACCEPT 2>/dev/null || "$fw" -I INPUT 1 -i mihomo0 -j ACCEPT
        "$fw" -C INPUT -i br-lan -p tcp -m conntrack --ctstate DNAT -j ACCEPT 2>/dev/null || "$fw" -I INPUT 1 -i br-lan -p tcp -m conntrack --ctstate DNAT -j ACCEPT
        "$fw" -C INPUT -i br-lan -p udp --dport 1053 -j ACCEPT 2>/dev/null || "$fw" -I INPUT 1 -i br-lan -p udp --dport 1053 -j ACCEPT
        "$fw" -C INPUT -i br-lan -p tcp --dport 1053 -j ACCEPT 2>/dev/null || "$fw" -I INPUT 1 -i br-lan -p tcp --dport 1053 -j ACCEPT
        "$fw" -t nat -C PREROUTING -i br-lan -p udp --dport 53 -j REDIRECT --to-ports 1053 2>/dev/null || "$fw" -t nat -I PREROUTING 1 -i br-lan -p udp --dport 53 -j REDIRECT --to-ports 1053
        "$fw" -t nat -C PREROUTING -i br-lan -p tcp --dport 53 -j REDIRECT --to-ports 1053 2>/dev/null || "$fw" -t nat -I PREROUTING 1 -i br-lan -p tcp --dport 53 -j REDIRECT --to-ports 1053
    else
        while "$fw" -t nat -D PREROUTING -i br-lan -p udp --dport 53 -j REDIRECT --to-ports 1053 2>/dev/null; do :; done
        while "$fw" -t nat -D PREROUTING -i br-lan -p tcp --dport 53 -j REDIRECT --to-ports 1053 2>/dev/null; do :; done
        while "$fw" -D INPUT -i br-lan -p udp --dport 1053 -j ACCEPT 2>/dev/null; do :; done
        while "$fw" -D INPUT -i br-lan -p tcp --dport 1053 -j ACCEPT 2>/dev/null; do :; done
        while "$fw" -D INPUT -i br-lan -p tcp -m conntrack --ctstate DNAT -j ACCEPT 2>/dev/null; do :; done
        while "$fw" -D INPUT -i mihomo0 -j ACCEPT 2>/dev/null; do :; done
        while "$fw" -D FORWARD -i br-lan -o mihomo0 -j ACCEPT 2>/dev/null; do :; done
        while "$fw" -D FORWARD -i mihomo0 -o br-lan -j ACCEPT 2>/dev/null; do :; done
    fi
done
