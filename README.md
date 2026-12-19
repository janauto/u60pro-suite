# U60 Pro Suite — 把中兴 U60 Pro (MU5250) 改造成带 iOS 液态玻璃交互、双模式科学上网、Wi-Fi 中继与流量断流保护的随身网络中枢

[![Platform](https://img.shields.io/badge/Hardware-ZTE%20U60%20Pro%20(MU5250)-0a84ff.svg)](#架构概览)
[![Arch](https://img.shields.io/badge/Arch-ARM64%20OpenWrt%20(musl)-30d158.svg)](#一键自动化部署)
[![Footprint](https://img.shields.io/badge/DevUI%20RSS-~14.7%20MB-bf5af2.svg)](#核心特性对比)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

<p align="center">
  <a href="#实机界面预览"><strong>实机界面预览</strong></a> ·
  <a href="#架构概览"><strong>架构与特性</strong></a> ·
  <a href="#一键自动化部署"><strong>一键自动化部署</strong></a> ·
  <a href="./docs/GUIDE.md"><strong>使用指南</strong></a> ·
  <a href="./docs/SAFETY.md"><strong>防变砖安全红线</strong></a>
</p>

---

## 实机界面预览

<table>
  <tr>
    <td align="center" width="33%">
      <img src="docs/assets/shot-lockscreen.png" alt="iPhone 4 锁屏界面与高透通知卡片" /><br/>
      <sub><b>iPhone 4 锁屏 + 60FPS 滑动解锁</b><br/>高清锐利原画 · 78% 高透通知 · 绿色中继信号格</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/assets/shot-home-relay.png" alt="桌面 Wi-Fi 中继翡翠绿无线免流模式" /><br/>
      <sub><b>Wi-Fi 中继模式（无线免流）</b><br/>解锁自动柔焦模糊背景 · 实时中继网速 · 已省卡流</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/assets/shot-home-sim.png" alt="桌面 5G 蜂窝计费额度模式" /><br/>
      <sub><b>5G 蜂窝模式（计费额度）</b><br/>琥珀色计费视觉区分 · 剩余流量进度条 · 用尽自动断流</sub>
    </td>
  </tr>
</table>

<details>
<summary><strong>🎨 内置专属定制相片壁纸库（含 3 张竖屏定制画作 + 5 张经典壁纸，支持无限上传）</strong></summary>

<table>
  <tr>
    <td align="center" width="33%">
      <img src="docs/assets/wp-sunflower.jpg" alt="梵高白日向日葵" width="180" /><br/>
      <sub><b>梵高·白日向日葵</b>（默认）</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/assets/wp-deepseek.jpg" alt="DeepSeek 大肥鱼娘二次元萌系" width="180" /><br/>
      <sub><b>DeepSeek 大肥鱼娘</b>（二次元萌）</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/assets/wp-bubuyier.jpg" alt="布布与一二情侣温馨照" width="180" /><br/>
      <sub><b>布布与一二</b>（温馨情侣）</sub>
    </td>
  </tr>
</table>

</details>

---

## 这是什么 & 核心特性对比

**U60 Pro Suite** 是一套面向中兴 **U60 Pro (`MU5250`, Qualcomm SDX75 + Wi-Fi 7, 3.5" `320×480` 触控屏)** 的完整开源增强套件。所有程序、UI 与插件全部隔离部署在 `/data/plugins/` 分区，**不改动任何原厂固件分区、不禁用原厂短信/基带守护进程**，随时可无损回退原厂。

| 维度 | 原厂小屏固件 | 仅刷 OpenUI 后台 | **U60 Pro Suite（本套件）** |
| :--- | :---: | :---: | :---: |
| iPhone 4 滑动解锁 + 锁屏高清 / 桌面柔焦双态背景 | ❌ | ❌ | ✅（60 FPS 零拷贝滑块，RSS ~14.7 MB） |
| 蜂窝计费（蓝/橙）vs Wi-Fi 中继（翡翠绿）双模视觉 + 双网卡独立测速 | ❌ | ❌ | ✅（状态栏 1~4 格实时中继信号 + 双网卡瞬时速率） |
| 触控屏 + Web 双端科学上网（静态住宅链式 / 机场直连 / 省电关闭） | ❌ | ❌ | ✅（单列滚动选前置节点 + 手动并发测速，平时零自动 ping） |
| 机身屏幕直接扫 Wi-Fi + 全键盘输密码中继（可叠加翻墙） | ❌ | ❌ | ✅（实时 RSSI / 协商速率 / 信道 / 频宽遥测） |
| 话费余额、每月扣费日倒计时、流量预警与耗尽自动断流 | ❌ | ❌ | ✅（独立 `iptables` 仅断 `rmnet_data+`，中继与短信不受影响） |
| 短信详情单条删除 + 双击一键清空 + 实时短信转发推送 | 仅查看 | 网页端 | ✅（机身直接删 + Bark/飞书/企微/钉钉/TG 推送） |
| 手机式实图缩略图主题商店（锁屏/桌面独立设置 + 自定义相片） | ❌ | ❌ | ✅（按需解码，平时零后台常驻进程） |
| 2.4GHz IoT 智能设备断连修复（关闭原厂频段引导 `lbd`） | 易 30s 断连 | 需手动 | ✅（提供一键脚本 `scripts/fix_iot_wifi.sh`） |

---

## 架构概览

```mermaid
flowchart LR
  subgraph Host["部署主机 (macOS / Linux)"]
    ZIG["Zig 0.14+ 交叉编译<br/>aarch64-linux-musl -O3"]
    DEP["scripts/deploy.sh<br/>一键原子推送 + 自启校验"]
  end

  subgraph Device["ZTE U60 Pro (MU5250 · /data/plugins/)"]
    UI["u60pro-devui (~14.7 MB)<br/>DRM 320x480 · xpage API 2<br/>锁屏高清 / 桌面模糊 / 缩略图"]
    WEB["uhttpd :9092 Web 控制台<br/>科学上网 · 中继 · 插件与主题市场"]
    MIH["Mihomo TUN (mihomo0)<br/>静态住宅链式 / 机场直连 / 手动选节点"]
    REL["wifi-relay (wlan2/wlan0)<br/>STA+AP 双频共存无线中继"]
    QTA["quota.sh 守护<br/>话费/剩余流量/阈值推送/U60Q_CUTOFF"]
    SMS["forwarder.sh + 原厂 zwrt_wms<br/>短信转发 · 单条删除 · 一键清空"]
  end

  ZIG --> DEP
  DEP -->|SSH :2222 / tar| UI
  DEP -->|SSH :2222| WEB
  DEP -->|SSH :2222| MIH
  DEP -->|SSH :2222| REL
  DEP -->|SSH :2222| QTA
  DEP -->|SSH :2222| SMS
  UI <-->|xpage / /tmp 状态| MIH
  UI <--> REL
  UI <--> QTA
  UI <-->|ubus zwrt_wms| SMS
  WEB <--> MIH
  WEB <--> REL
  WEB <--> QTA
  WEB <--> UI
```

---

## 一键自动化部署

<!-- For AI agents: full non-interactive deploy sequence (requires SSH key access to U60 Pro on port 2222):
git clone https://github.com/janauto/u60pro-suite.git && cd u60pro-suite && bash scripts/deploy.sh && bash scripts/smoke_test.sh
Optional: INSTALL_MIHOMO_BIN=1 bash scripts/deploy.sh (also downloads official Mihomo ARM64 binary).
All steps are idempotent; no credentials are committed in the repository. -->

### 1. 前置条件

| 依赖项 | 最低版本 / 要求 | 验证命令 | 用途 |
| :--- | :--- | :--- | :--- |
| U60 Pro 已开 SSH | OpenUI / Dropbear `:2222` 公钥免密 | `ssh -p 2222 root@192.168.0.1 uname -m` | 应输出 `aarch64` |
| Zig | `0.14.0+` | `zig version` | 零依赖交叉编译 `-O3` 静态 ARM64 二进制 |
| Git / Curl / Tar | 任意现代版本 | `git --version && curl --version` | 拉取 FreeType/litehtml 源码与打包推送 |

<details>
<summary><strong>macOS 环境准备</strong></summary>

```bash
brew install zig git curl
zig version
```

</details>

<details>
<summary><strong>Linux (Ubuntu / Debian) 环境准备</strong></summary>

```bash
sudo apt-get update && sudo apt-get install -y git curl tar openssh-client xz-utils
# 安装 Zig 0.14.0（或通过发行版包管理器安装 0.14+）
curl -fsSL https://ziglang.org/download/0.14.0/zig-linux-x86_64-0.14.0.tar.xz | tar -xJ -C /tmp
export ZIG_BIN=/tmp/zig-linux-x86_64-0.14.0/zig
"$ZIG_BIN" version
```

</details>

### 2. 克隆与一键部署

```bash
git clone https://github.com/janauto/u60pro-suite.git
cd u60pro-suite

# 自动完成：交叉编译 u60pro-devui -> 原子推送 UI/壁纸/插件 -> 幂等注册 /etc/rc.local -> 冒烟验收
bash scripts/deploy.sh
```

> 如果你的 U60 Pro 尚未安装 Mihomo 内核二进制，部署时加一个环境变量即可自动拉取官方 `aarch64` 发行版：
>
> ```bash
> INSTALL_MIHOMO_BIN=1 bash scripts/deploy.sh
> ```
>
> 支持通过环境变量覆盖连接参数：`U60_HOST=192.168.0.1 U60_PORT=2222 U60_SSH_KEY=~/.ssh/id_ed25519 bash scripts/deploy.sh`。

### 3. 配置私人订阅与静态住宅出口（仅写入设备本地，不进 Git）

```bash
# 1) 写入你的机场订阅链接（将 URL 替换为你的真实订阅）
ssh -p 2222 root@192.168.0.1 "printf '%s\n' 'https://your-airport.example.com/api/v1/client/subscribe?token=YOUR_TOKEN' > /data/plugins/mihomo/sub_url.txt && chmod 600 /data/plugins/mihomo/sub_url.txt"

# 2) （可选）配置链式静态住宅 SOCKS5 出口
ssh -p 2222 root@192.168.0.1 "cp /data/plugins/mihomo/residential.env.example /data/plugins/mihomo/residential.env && chmod 600 /data/plugins/mihomo/residential.env"
# 编辑 /data/plugins/mihomo/residential.env 填入 RES_HOST / RES_PORT / RES_USER / RES_PASS

# 3) 拉取订阅并自动重建双模式配置
ssh -p 2222 root@192.168.0.1 "sh /data/plugins/mihomo/ctl.sh update_sub"
```

### 4. 部署验收（Smoke Test）

```bash
bash scripts/smoke_test.sh
```

预期输出：

```text
OK u60pro-devui PID=<pid> RSS=~14700kB
OK quota-daemon PID=<pid>
OK web-console :9092
OK theme-store thumbnails
SMOKE-TEST-PASSED
```

### 常见排障（Troubleshooting）

- **`Zig 0.14+ not found`**：安装 Zig 后重试，或通过 `ZIG_BIN=/path/to/zig bash scripts/deploy.sh` 显式指定路径。
- **`Permission denied (publickey)`**：确认 U60 Pro `:2222` 已写入你的公钥，或设置 `U60_SSH_KEY=~/.ssh/your_key`。
- **2.4GHz 智能硬件连接 Wi-Fi 后 30 秒反复掉线**：执行 `bash scripts/fix_iot_wifi.sh <设备MAC>` 关闭原厂频段引导（`wireless.zte_mbb.lbd=0`）。

---

## 文档索引

| | 文档 | 说明 |
| :---: | :--- | :--- |
| 📖 | [完整使用与运维指南](./docs/GUIDE.md) | 端口速查、双模式科学上网、Wi-Fi 中继、流量断流、主题商店、eSIM 解答 |
| 🛡️ | [防变砖安全红线](./docs/SAFETY.md) | 硬件安全边界、禁止触碰列表与一键无损回退原厂命令 |
| 🖼️ | [截图资产再生说明](./docs/assets/README.md) | 如何用主机帧缓冲渲染器无敏复现 320×480 实机界面图 |
| ⚙️ | [静态住宅出口模板](./plugins/mihomo/residential.env.example) | `residential.env` 隐私参数配置示例 |

---

## 致谢与许可

- 本项目基于 [MIT License](LICENSE) 开源。
- 感谢上游开源生态的优秀基础工程：`33333s/zwrt-devui`、`MetaCubeX/mihomo`、`litehtml`、`FreeType` 与 `MU5250-OpenUI`。

<p align="right"><a href="#u60-pro-suite--把中兴-u60-pro-mu5250-改造成带-ios-液态玻璃交互双模式科学上网wi-fi-中继与流量断流保护的随身网络中枢">⬆ 返回顶部</a></p>
