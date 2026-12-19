#!/bin/sh
set -eu

BASE="${MIHOMO_BASE:-/data/plugins/mihomo}"
SUB_RAW="$BASE/sub_raw.yaml"
OUT_RES="$BASE/config_residential.yaml"
OUT_AIR="$BASE/config_airport.yaml"

# Load private static residential SOCKS5 exit node from $BASE/residential.env (never commit secrets!)
RES_NAME="🏠 静态住宅出口"
RES_HOST="your-static-ip.example.com"
RES_PORT="443"
RES_USER="YOUR_SOCKS5_USER"
RES_PASS="YOUR_SOCKS5_PASS"
SUB_DIRECT_IP=""
[ -f "$BASE/residential.env" ] && . "$BASE/residential.env"

[ -s "$SUB_RAW" ] || { echo "Missing $SUB_RAW" >&2; exit 1; }

TMP_PROXIES=$(mktemp)
TMP_NAMES=$(mktemp)
trap 'rm -f "$TMP_PROXIES" "$TMP_NAMES"' EXIT

# Extract real proxy entries from single-line or multi-line Clash YAML proxies section
awk '
BEGIN { in_proxies=0 }
/^proxies:[[:space:]]*$/ { in_proxies=1; next }
in_proxies && /^[A-Za-z0-9_-]+:/ { in_proxies=0 }
in_proxies && /^[[:space:]]*-[[:space:]]*\{/ {
    line = $0
    # Extract name
    name = ""
    if (match(line, /name:[[:space:]]*'\''[^'\'']+'\''/)) {
        s = substr(line, RSTART, RLENGTH)
        sub(/^name:[[:space:]]*'\''/, "", s)
        sub(/'\''$/, "", s)
        name = s
    } else if (match(line, /name:[[:space:]]*"[^"]+"/)) {
        s = substr(line, RSTART, RLENGTH)
        sub(/^name:[[:space:]]*"/, "", s)
        sub(/"$/, "", s)
        name = s
    } else if (match(line, /name:[[:space:]]*[^,}]+/)) {
        s = substr(line, RSTART, RLENGTH)
        sub(/^name:[[:space:]]*/, "", s)
        sub(/[[:space:]]+$/, "", s)
        name = s
    }
    if (name == "") next
    # Skip non-node info banners
    if (name ~ /剩余流量|套餐到期|过滤掉|官网|重置|到期|Traffic|Expire/) next
    # Normalize indent to 2 spaces
    sub(/^[[:space:]]*/, "  ", line)
    print line > "'"$TMP_PROXIES"'"
    # Escape single quotes for YAML single-quoted string
    gsub(/'\''/, "'\'''\''", name)
    print "      - '\''" name "'\''" > "'"$TMP_NAMES"'"
}
' "$SUB_RAW"

NODE_COUNT=$(wc -l < "$TMP_NAMES" | tr -d ' ')
[ "$NODE_COUNT" -gt 0 ] || { echo "No valid proxy nodes extracted from $SUB_RAW" >&2; exit 1; }

write_common_head() {
cat <<'HEAD_EOF'
mixed-port: 7890
allow-lan: true
bind-address: "*"
mode: rule
log-level: warning
ipv6: false
tcp-concurrent: true
unified-delay: true
external-controller: "0.0.0.0:9091"
external-ui: "/data/plugins/mihomo/ui"
geodata-mode: true
geo-auto-update: false
profile:
  store-selected: true
  store-fake-ip: true

tun:
  enable: true
  device: mihomo0
  stack: system
  dns-hijack:
    - any:53
    - tcp://any:53
  auto-route: true
  auto-redirect: true
  auto-detect-interface: true
  strict-route: false

dns:
  enable: true
  listen: "0.0.0.0:1053"
  ipv6: false
  prefer-h3: false
  respect-rules: true
  use-system-hosts: false
  cache-algorithm: arc
  enhanced-mode: fake-ip
  fake-ip-range: "198.18.0.1/16"
  fake-ip-filter:
    - "+.lan"
    - "+.local"
    - "*.localdomain"
    - "*.localhost"
    - "*.invalid"
    - "+.pool.ntp.org"
    - "time.*.com"
    - "ntp.*.com"
    - "+.edu.cn"
    - "*.ntp.org.cn"
    - "time1.cloud.tencent.com"
    - "+.msftconnecttest.com"
    - "+.msftncsi.com"
    - "localhost.ptlogin2.qq.com"
    - "localhost.sec.qq.com"
    - "localhost.work.weixin.qq.com"
    - "+.srv.nintendo.net"
    - "+.stun.playstation.net"
    - "xbox.*.microsoft.com"
    - "xnotify.xboxlive.com"
    - "+.stun.*.*"
    - "+.stun.*.*.*"
    - "+.stun.*.*.*.*"
    - "stun.l.google.com"
    - "lens.l.google.com"
    - "music.163.com"
    - "*.music.163.com"
    - "*.126.net"
    - "musicapi.taihe.com"
    - "music.taihe.com"
    - "songsearch.kugou.com"
    - "trackercdn.kugou.com"
    - "*.kuwo.cn"
    - "y.qq.com"
    - "*.y.qq.com"
    - "*.music.migu.cn"
    - "music.migu.cn"
    - "mesu.apple.com"
    - "swscan.apple.com"
    - "swdownload.apple.com"
  default-nameserver:
    - "223.5.5.5"
    - "1.2.4.8"
  nameserver:
    - "https://cloudflare-dns.com/dns-query"
    - "https://8.8.4.4/dns-query"
  proxy-server-nameserver:
    - "https://223.5.5.5/dns-query"
    - "https://doh.pub/dns-query"
  direct-nameserver:
    - "https://223.5.5.5/dns-query"
    - "https://doh.pub/dns-query"
  direct-nameserver-follow-policy: false
  nameserver-policy:
    "geosite:cn":
      - "https://223.5.5.5/dns-query"
      - "https://doh.pub/dns-query"

proxies:
HEAD_EOF
cat "$TMP_PROXIES"
cat <<RES_PROXY_EOF
  - name: "🏠 静态IP台湾"
    type: socks5
    server: ${RES_HOST}
    port: ${RES_PORT}
    username: "${RES_USER}"
    password: "${RES_PASS}"
    tls: false
    udp: true
    dialer-proxy: "✈️ 前置中转"

proxy-groups:
  - name: "⚡ 自动测速"
    type: url-test
    url: "http://www.gstatic.com/generate_204"
    interval: 86400
    lazy: true
    tolerance: 50
    proxies:
RES_PROXY_EOF
cat "$TMP_NAMES"
cat <<'GROUPS1B_EOF'
  - name: "✈️ 前置中转"
    type: select
    proxies:
      - "⚡ 自动测速"
GROUPS1B_EOF
cat "$TMP_NAMES"
cat <<'GROUPS2_EOF'
  - name: "🏠 静态住宅IP"
    type: select
    proxies:
      - "🏠 静态IP台湾"
  - name: "🌍 普通代理"
    type: select
    proxies:
      - "✈️ 前置中转"
GROUPS2_EOF
cat "$TMP_NAMES"
cat <<'GROUPS3_EOF'
      - "DIRECT"

rules:
  # 局域网 / 私有地址与订阅服务器直连
  - "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve"
  - "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve"
  - "IP-CIDR,172.16.0.0/12,DIRECT,no-resolve"
  - "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve"
  - "IP-CIDR,169.254.0.0/16,DIRECT,no-resolve"
  - "IP-CIDR,224.0.0.0/4,DIRECT,no-resolve"
  - "IP-CIDR,255.255.255.255/32,DIRECT,no-resolve"
GROUPS3_EOF
[ -n "$SUB_DIRECT_IP" ] && printf '  - "IP-CIDR,%s/32,DIRECT,no-resolve"\n' "$SUB_DIRECT_IP"
cat <<'GROUPS3B_EOF'

  # 中国大陆域名
  - "DOMAIN-SUFFIX,cn,DIRECT"

  # Bilibili
  - "DOMAIN-SUFFIX,bilibili.com,DIRECT"
  - "DOMAIN-SUFFIX,biliapi.com,DIRECT"
  - "DOMAIN-SUFFIX,biliapi.net,DIRECT"
  - "DOMAIN-SUFFIX,hdslb.com,DIRECT"
  - "DOMAIN-SUFFIX,acgvideo.com,DIRECT"

  # 微信 / QQ / 企业微信
  - "DOMAIN-SUFFIX,wechat.com,DIRECT"
  - "DOMAIN-SUFFIX,weixin.qq.com,DIRECT"
  - "DOMAIN-SUFFIX,wx.qq.com,DIRECT"
  - "DOMAIN-SUFFIX,qq.com,DIRECT"
  - "DOMAIN-SUFFIX,tencent.com,DIRECT"
  - "DOMAIN-SUFFIX,gtimg.com,DIRECT"
  - "DOMAIN-SUFFIX,qpic.cn,DIRECT"
  - "DOMAIN-SUFFIX,idqqimg.com,DIRECT"
  - "DOMAIN-SUFFIX,servicewechat.com,DIRECT"
  - "DOMAIN-SUFFIX,work.weixin.qq.com,DIRECT"
  - "DOMAIN-SUFFIX,wecom.work,DIRECT"

  # 钉钉 / 阿里系
  - "DOMAIN-SUFFIX,dingtalk.com,DIRECT"
  - "DOMAIN-SUFFIX,dingtalkapps.com,DIRECT"
  - "DOMAIN-SUFFIX,alicdn.com,DIRECT"
  - "DOMAIN-SUFFIX,alikunlun.com,DIRECT"
  - "DOMAIN-SUFFIX,aliyun.com,DIRECT"
  - "DOMAIN-SUFFIX,aliyuncs.com,DIRECT"
  - "DOMAIN-SUFFIX,alibaba.com,DIRECT"
  - "DOMAIN-SUFFIX,taobao.com,DIRECT"
  - "DOMAIN-SUFFIX,tmall.com,DIRECT"
  - "DOMAIN-SUFFIX,tmall.hk,DIRECT"
  - "DOMAIN-SUFFIX,alipay.com,DIRECT"
  - "DOMAIN-SUFFIX,amap.com,DIRECT"
  - "DOMAIN-SUFFIX,autonavi.com,DIRECT"

  # 飞书 / 字节 / 豆包 / 抖音
  - "DOMAIN-SUFFIX,feishu.cn,DIRECT"
  - "DOMAIN-SUFFIX,feishu.net,DIRECT"
  - "DOMAIN-SUFFIX,larksuite.com,DIRECT"
  - "DOMAIN-SUFFIX,bytedance.com,DIRECT"
  - "DOMAIN-SUFFIX,bytedance.net,DIRECT"
  - "DOMAIN-SUFFIX,bytecdn.cn,DIRECT"
  - "DOMAIN-SUFFIX,byteimg.com,DIRECT"
  - "DOMAIN-SUFFIX,bytescm.com,DIRECT"
  - "DOMAIN-SUFFIX,doubao.com,DIRECT"
  - "DOMAIN-SUFFIX,doubao.com.cn,DIRECT"
  - "DOMAIN-SUFFIX,volces.com,DIRECT"
  - "DOMAIN-SUFFIX,volcengine.com,DIRECT"
  - "DOMAIN-SUFFIX,zijieapi.com,DIRECT"
  - "DOMAIN-SUFFIX,zijieapi.com.cn,DIRECT"
  - "DOMAIN-SUFFIX,snssdk.com,DIRECT"
  - "DOMAIN-SUFFIX,pstatp.com,DIRECT"
  - "DOMAIN-SUFFIX,toutiao.com,DIRECT"
  - "DOMAIN-SUFFIX,douyin.com,DIRECT"
  - "DOMAIN-SUFFIX,douyinpic.com,DIRECT"
  - "DOMAIN-SUFFIX,douyinstatic.com,DIRECT"

  # 百度
  - "DOMAIN-SUFFIX,baidu.com,DIRECT"
  - "DOMAIN-SUFFIX,bdstatic.com,DIRECT"
  - "DOMAIN-SUFFIX,baidubce.com,DIRECT"
  - "DOMAIN-SUFFIX,baidubcr.com,DIRECT"

  # 小红书
  - "DOMAIN-SUFFIX,xiaohongshu.com,DIRECT"
  - "DOMAIN-SUFFIX,xhscdn.com,DIRECT"
  - "DOMAIN-SUFFIX,xhscdn.net,DIRECT"

  # 京东 / 拼多多 / 美团
  - "DOMAIN-SUFFIX,jd.com,DIRECT"
  - "DOMAIN-SUFFIX,jd.hk,DIRECT"
  - "DOMAIN-SUFFIX,360buyimg.com,DIRECT"
  - "DOMAIN-SUFFIX,pinduoduo.com,DIRECT"
  - "DOMAIN-SUFFIX,yangkeduo.com,DIRECT"
  - "DOMAIN-SUFFIX,meituan.com,DIRECT"
  - "DOMAIN-SUFFIX,meituan.net,DIRECT"
  - "DOMAIN-SUFFIX,sankuai.com,DIRECT"

  # 网易 / 新浪 / 搜狐 / 知乎 / 豆瓣
  - "DOMAIN-SUFFIX,163.com,DIRECT"
  - "DOMAIN-SUFFIX,126.net,DIRECT"
  - "DOMAIN-SUFFIX,127.net,DIRECT"
  - "DOMAIN-SUFFIX,netease.com,DIRECT"
  - "DOMAIN-SUFFIX,sina.com,DIRECT"
  - "DOMAIN-SUFFIX,weibo.com,DIRECT"
  - "DOMAIN-SUFFIX,weibocdn.com,DIRECT"
  - "DOMAIN-SUFFIX,sohu.com,DIRECT"
  - "DOMAIN-SUFFIX,sohucs.com,DIRECT"
  - "DOMAIN-SUFFIX,zhihu.com,DIRECT"
  - "DOMAIN-SUFFIX,zhimg.com,DIRECT"
  - "DOMAIN-SUFFIX,douban.com,DIRECT"
  - "DOMAIN-SUFFIX,doubanio.com,DIRECT"

  # 国内办公 / 文档 / 云服务
  - "DOMAIN-SUFFIX,kingsoft.com,DIRECT"
  - "DOMAIN-SUFFIX,wpscdn.cn,DIRECT"
  - "DOMAIN-SUFFIX,wps.com,DIRECT"
  - "DOMAIN-SUFFIX,teambition.com,DIRECT"
  - "DOMAIN-SUFFIX,yuque.com,DIRECT"
  - "DOMAIN-SUFFIX,lanhuapp.com,DIRECT"
  - "DOMAIN-SUFFIX,modao.cc,DIRECT"
  - "DOMAIN-SUFFIX,figma.cool,DIRECT"

  # 国内金融 / 生活服务
  - "DOMAIN-SUFFIX,eastmoney.com,DIRECT"
  - "DOMAIN-SUFFIX,dfcfw.com,DIRECT"
  - "DOMAIN-SUFFIX,futu5.com,DIRECT"
  - "DOMAIN-SUFFIX,futunn.com,DIRECT"
  - "DOMAIN-SUFFIX,cmbchina.com,DIRECT"
  - "DOMAIN-SUFFIX,abchina.com,DIRECT"
  - "DOMAIN-SUFFIX,ctrip.com,DIRECT"
  - "DOMAIN-SUFFIX,qyer.com,DIRECT"

  # 国内 DNS / NTP / 连通性检测
  - "DOMAIN-SUFFIX,dns.pub,DIRECT"
  - "DOMAIN-SUFFIX,doh.pub,DIRECT"
  - "DOMAIN-SUFFIX,ntp.org.cn,DIRECT"
  - "DOMAIN-SUFFIX,msftconnecttest.com,DIRECT"
  - "DOMAIN-SUFFIX,msftncsi.com,DIRECT"

  # Apple / Microsoft 常用服务直连
  - "DOMAIN-SUFFIX,apple.com,DIRECT"
  - "DOMAIN-SUFFIX,apple.com.cn,DIRECT"
  - "DOMAIN-SUFFIX,icloud.com,DIRECT"
  - "DOMAIN-SUFFIX,icloud.com.cn,DIRECT"
  - "DOMAIN-SUFFIX,cdn-apple.com,DIRECT"
  - "DOMAIN-SUFFIX,mzstatic.com,DIRECT"
  - "DOMAIN-SUFFIX,aaplimg.com,DIRECT"
  - "DOMAIN-SUFFIX,appstore.com,DIRECT"
  - "DOMAIN-SUFFIX,microsoft.com,DIRECT"
  - "DOMAIN-SUFFIX,windows.com,DIRECT"
  - "DOMAIN-SUFFIX,windowsupdate.com,DIRECT"
  - "DOMAIN-SUFFIX,office365.com,DIRECT"
  - "DOMAIN-SUFFIX,outlook.com,DIRECT"
  - "DOMAIN-SUFFIX,live.com,DIRECT"
  - "DOMAIN-SUFFIX,s-microsoft.com,DIRECT"
  - "DOMAIN-SUFFIX,msecnd.net,DIRECT"
GROUPS3B_EOF
}

# 1) Build residential custom mode config
{
  write_common_head
  cat <<'RES_RULES_EOF'

  # YouTube / 国外视频流媒体：优先走前置中转（置于 googleapis.com 之前防止被覆盖）
  - "DOMAIN-SUFFIX,youtube.com,✈️ 前置中转"
  - "DOMAIN-SUFFIX,youtu.be,✈️ 前置中转"
  - "DOMAIN-SUFFIX,googlevideo.com,✈️ 前置中转"
  - "DOMAIN-SUFFIX,youtubei.googleapis.com,✈️ 前置中转"
  - "DOMAIN-SUFFIX,ytimg.com,✈️ 前置中转"
  - "DOMAIN-KEYWORD,youtube,✈️ 前置中转"
  - "DOMAIN-KEYWORD,cliproxy.com,✈️ 前置中转"

  # AI / 海外账号相关走静态住宅 IP
  - "DOMAIN-SUFFIX,openai.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,chatgpt.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,oaistatic.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,oaiusercontent.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,openaiapi-site.azureedge.net,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,openaicom.imgix.net,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,openaicomproductionae4b.blob.core.windows.net,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,production-openaicom-storage.azureedge.net,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,auth0.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,arkoselabs.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,client-api.arkoselabs.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,statsigapi.net,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,featuregates.org,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,intercom.io,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,intercomcdn.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,sentry.io,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,stripe.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,livekit.cloud,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,host.livekit.cloud,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,turn.livekit.cloud,🏠 静态住宅IP"

  - "DOMAIN-SUFFIX,anthropic.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,claude.ai,🏠 静态住宅IP"

  - "DOMAIN-SUFFIX,google.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,gstatic.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,googleapis.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,googleusercontent.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,ggpht.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,recaptcha.net,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,accounts.google.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,gemini.google.com,🏠 静态住宅IP"

  - "DOMAIN-SUFFIX,perplexity.ai,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,poe.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,cursor.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,cursor.sh,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,github.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,github.io,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,githubusercontent.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,githubassets.com,🏠 静态住宅IP"

  - "DOMAIN-SUFFIX,x.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,twitter.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,twimg.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,discord.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,discordapp.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,discord.gg,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,t.me,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,telegram.org,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,telegram.me,🏠 静态住宅IP"

  # IP / DNS 检测网站
  - "DOMAIN-SUFFIX,ipinfo.io,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,whatismyip.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,ipleak.net,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,browserleaks.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,dnsleaktest.com,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,whoer.net,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,ip.sb,🏠 静态住宅IP"
  - "DOMAIN-SUFFIX,ip-api.com,🏠 静态住宅IP"

  # 中国大陆 IP 直连
  - "GEOIP,CN,DIRECT"

  # 其他所有未命中的国外网站全部走静态住宅 IP
  - "MATCH,🏠 静态住宅IP"
RES_RULES_EOF
} > "$OUT_RES.tmp" && mv -f "$OUT_RES.tmp" "$OUT_RES"
chmod 600 "$OUT_RES"

# 2) Build airport direct mode config (domestic direct + all foreign via 🌍 普通代理 -> default ✈️ 前置中转)
{
  write_common_head
  cat <<'AIR_RULES_EOF'

  # 中国大陆 IP 直连
  - "GEOIP,CN,DIRECT"

  # 其余所有海外流量直接走前置机场代理（可在面板自由切换节点）
  - "MATCH,🌍 普通代理"
AIR_RULES_EOF
} > "$OUT_AIR.tmp" && mv -f "$OUT_AIR.tmp" "$OUT_AIR"
chmod 600 "$OUT_AIR"

echo "Built dual configs successfully ($NODE_COUNT airport nodes + 1 residential node)"
