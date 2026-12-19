# 防变砖与安全红线（SAFETY.md）

本套件的所有自定义程序、UI 与插件均严格隔离在 `/data/plugins/` 分区，遵循以下硬件安全红线，确保随时可无损回退原厂状态。

## 1. 绝对禁止的操作
- **禁止刷写或擦除任何底层分区**（`boot`、`rootfs`、`modem`、`abl`、`xbl` 等）。
- **禁止关闭或卸载原厂核心守护进程**（特别是 `zte_topsw_devui`、`zte_topsw_wms`、`zte_topsw_nwinfo` 等），切勿执行 `/etc/init.d/<vendor> disable`。
  - `u60pro-devui` 仅在开机启动完成后安全接管 DRM 屏幕帧缓冲；删除 `/data/plugins/u60pro-devui` 并重启即可 100% 恢复原厂小屏。
- **禁止在线修改 `usb_op` / 误关 USB RNDIS 调试通道**，防止失去本地恢复链路。
- **修改 `/etc/rc.local` 必须先 `sh -n` 语法校验并备份**，防止启动脚本中断。
- **禁止向基带强刷第三方 eUICC / 修改 IMEI NV**：U60 Pro 未开放标准消费级 eSIM LPA，如需用海外 eSIM 请使用插入外置 Nano-SIM 卡槽的实体可写 eUICC 卡（如 `eSTK.me` / `9eSIM` / `5ber`）。

## 2. 推荐前置保护
- **关闭原厂 FOTA 在线更新**（`dm_update_mode=0`），防止官方 OTA 静默覆盖高级后台或关闭 SSH。
- **SSH 仅允许公钥认证**（`Dropbear :2222`），不开放弱口令登录。
- **流量耗尽自动断流仅作用于蜂窝网卡 `rmnet_data+`**：使用独立 `iptables/ip6tables` 链 `U60Q_CUTOFF`，断流期间 **Wi-Fi 中继、短信收发、本地 Web 管理台与 SSH 均 100% 正常**，随时可一键恢复。

## 3. 一键回退原厂（零风险恢复）
```bash
ssh -p 2222 root@192.168.0.1 '
  killall u60pro-devui 2>/dev/null || true
  sh /data/plugins/mihomo/ctl.sh stop 2>/dev/null || true
  sh /data/plugins/quota/quota.sh restore-now 2>/dev/null || true
  cp -f /etc/rc.local.bak.u60suite /etc/rc.local 2>/dev/null || true
  /etc/init.d/zte_topsw_devui restart 2>/dev/null || reboot
'
```
