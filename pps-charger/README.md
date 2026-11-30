# pps-charger（可选安装，默认启用）：受控 11V PPS 快充

插上支持 PPS 的 PD 充电器后，把设备从 9V/3A 固定契约（27W）切到 **11V PPS**，
用 8 秒一次 **keep-alive** 维持契约，并按电池温度分档限流。实测（50–56% 电量）：

| 模式 | 电池侧功率 | 备注 |
|---|---|---|
| 9V/3A 固定（不装/未启用本组件） | ~18.9W | 稳定，SMB5 + bq2597x 双泵 |
| PPS 9V keep-alive（4.5A→3.35A 分档） | ~20.5W | 契约稳定，无 hard reset |
| **PPS 11V keep-alive（4.5A→3.375A 分档）** | **~20.5W 持续；短测 11V/4A 可到 23.5W+** | 温度约 40°C，41.5°C 回退 |

> 关键发现：本机 100W PD 头的 PPS 有 **~13 秒看门狗**——建立契约后不再发请求就会
> **充电器主动 Hard Reset**（TCPM 日志 `Received hard reset`）。每隔 ≤8 秒重发一次
> 当前 PPS 请求即可稳定保持；每次重协商后还要重设 SMB5 输入限流（ICL），否则充电会掉。
> 源 PPS 能力随充电器端口变化（3.3–11V/2.75A 或 3.3–21V/5A），服务从 TCPM debugfs 读取。

## 策略

- 仅当源**当前生效类型**为 `[PD]`/`[PD_PPS]`、且 `Source_Capabilities` 确实带 PPS APDO、电量 < 88%、温度 < 41.5°C 时启用 11V；A 口 DCP/固定 5V 源直接跳过，不再写 `online=2`；
- 请求电流 = min(源 PPS 上限, **4.5A**) 再按温度分档：**100% / 75% / 55%**
  （11V 下约 4.5A/3.375A/2.475A，输入上限约 49.5W）；
- 每 **8 秒** keep-alive 重发当前请求，并重设 SMB5 ICL=3A；
- 温度 ≥41.5°C、电量 ≥88%、**或 SMB5 报 `Full` 但真实电量未满**（~90% 常见，提前顶到浮充）
  → 退回 9V 固定档，交给 SMB5 涓流/分段曲线继续充到 100%；降到 ≤38.5°C 再尝试；
- PPS 掉线自动检测并退避重试（30s 起，最长 5 分钟）；拔线/停服务自动回退固定档。

> 2026-11-30 修正：原判断 `'PD_PPS' in usb_type` 对整个字符串永远成立（串里总列出 PD_PPS），
> 会对 A 口 DCP 反复尝试并刷 `EOPNOTSUPP`；现在只看 `[...]` 当前生效值，并用
> `read_pps_max_ua()` 确认源真有 PPS APDO。

## 控制中心显示充电功率（`charge-meter@elish` 扩展）

`install.sh` 同时安装一个纯用户级 GNOME 46 扩展：控制中心新增「充电功率」格子，
每 3 秒读取两块 `bq27z561` 的 `current_now × voltage_now` 并显示
`充电 20.5W` / `放电 8.2W` / `充电 已充满`（短标题，慢充/涓流也按实际功率显示），点击打开设置→电源。
不修改任何系统文件；GNOME 46 需要注销/重新登录后出现。

## 安装 / 使用

```bash
sudo ./pps-charger/install.sh        # 安装并启用（含控制中心充电功率扩展）
sudo ./pps-charger/verify.sh         # 自检（未安装则 SKIP）
journalctl -u elish-pps-charger -f   # 日志
sudo /usr/local/sbin/elish-pps-charger --revert   # 手动回退 9V
sudo systemctl disable --now elish-pps-charger    # 临时停用
sudo ./pps-charger/uninstall.sh      # 卸载并回退 9V
```

一键安装器里是可选组件：`sudo ./install.sh ... --with-pps-charger`（默认不装）。

## 注意

- **只适用于稳定支持 PPS 的充电器**；本机 100W 头靠 keep-alive 才能稳住，其他充电器行为可能不同；
- 90% 以上不再退出 PPS，而是把电流降到 1A 保持高压；97% 后才回退固定档；
- 温度到 41.5°C 会退回固定档，但 SMB5 输入限流不可写、双泵仍发热，强散热（不盖保护套）很重要；
- 本组件不改变 SMB5 `soc-step` 曲线和 bq2597x 满电保护；
- 原厂 66W 是 11V/6A 私有协议；本组件是标准 PPS 路线，实测 ~20.5W 持续（比固定档 +8%）。
