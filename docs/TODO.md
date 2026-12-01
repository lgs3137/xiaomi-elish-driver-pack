# 整机未完成事项（TODO）

更新于 **2026-11-30**。本文件只列**仍未完成/未验证**的项与明确的“不做”结论；
已完成项见 [`HISTORY.md`](HISTORY.md)、[`../README.md`](../README.md) 与各子包 README。
硬件/驱动当前状态以 [`HARDWARE-STATUS.md`](HARDWARE-STATUS.md) 为权威；升级影响见
[`UPGRADE-IMPACT-ALL.md`](UPGRADE-IMPACT-ALL.md)；总自检：`sudo ./install/check-all.sh`。

---

## 1. Linux 充电栈：继续提高持续功率（中）

现状（2026-11-30）：PD 9V + bq2597x 双泵（~18–20W）；A 口 QC2.0/3.0（`0018`）实测 ~20W；可选
`pps-charger/` 用 11V keep-alive，50–56% 电量电池侧 ~20.5W（温度 ≥41.5°C 回退）；
`usb_type` 仍 DCP、`tcpm-source-psy` 仍 5V 是正常的（QC 不经 TCPM）；
~90% 时 SMB5 提前报 `Full`，服务退出 PPS 交给涓流/分段曲线充到 100%。
QC >90% 的 `vbat-high` 误降档（1.5A→500mA）已由 `0019` 修复；5V 下误开 2:1 泵
已由 `0020` 门控；QC 9V 允许缺失已由 `0021` 补上；90% 以上回到 5V 主充的
`0022` 已写入 boot_b；`0023` 修复 88% 以下恢复仍卡 5V；`0024` 修复首次低电量插入
仍 5V。重启后需复测：90→100%、90% 放电到 73% 再插回、以及 74% 冷启动插 QC 均能回 9V。

剩余：
1. **驱动层温度门控**：现在只有 PPS 服务按温度回退，SMB5 输入限流不可写、双泵仍会发热
   （约 40°C 就受限），需要内核里对泵 + FCC 做温控曲线才能更长时间高功率；
2. **5V/3A DCP 档**电流上限（目前保守 1.5A）；
3. **66W**：需要原厂 11V/6A 私有协议 + 双泵协同；标准 PPS 受充电头 ~13s 看门狗限制，
   keep-alive 能保契约但持续功率 ~20.5W。暂不投入。

验收：反复 suspend/resume、插拔、不同充电器；PD 9V 电池侧 ≥15W 稳定、温度受控；
PPS 不触发异常硬复位；高电量能正常涓流到 100%。

## 2. 原始陀螺 / 磁力计三轴 / 接近/SAR 用户态暴露（中）

- 现状：加速度/环境光/旋转矢量方向/指南针 heading 已可用；原始陀螺、磁力计三轴（μT）、
  接近/SAR 未通过 libssc/udev 暴露（`HasProximity=false`）。
- 下一步：在 libssc/udev 层补 sensor type/scale/units（非硬件驱动问题）。
- 验收：`gdbus`/iio-sensor-proxy 能读到 gyro、mag 三轴、proximity。

## 3. pogo 键盘唤醒假死：内核侧根治（暂缓 / 待评估）

- 现状：默认组件 `pogo/` 已用**用户态自动复位**兜底（唤醒后 +3s 脉冲键盘 reset GPIO）；
  根因与实测证据见 [`HARDWARE-STATUS.md`](HARDWARE-STATUS.md) §2.2 与 [`HISTORY.md`](HISTORY.md)。
- **当前方案的代价（接受后再评估是否需要内核侧）**：每次唤醒键盘重枚举 ~1–1.5s、USB Device
  号递增、input/event 节点重建；唤醒后 ~3s 内打字可能丢键；无条件复位（假死无法可靠检测）；
  长睡 + Firefox 时 `68-touch-fix` 会在唤醒 +5s 再 `rtcwake -m freeze` 一次，本 hook 的
  复位在 +3s，若那次 freeze 再次弄死键盘，本次唤醒内不会二次复位（该场景未覆盖）。
- 已知排除：卡点在**键盘 MCU/HID 侧**；关闭 host wakeup 强制
  `dwc3_core_exit()`+`dwc3_core_init_for_resume()`（实验 A）无效，`authorized`/`USBDEVFS_RESET`
  也无效；“重初始化 DWC3/PHY”方向基本排除。
- 若推进：内核在 xHCI resume 完成后按序脉冲 reset（需先评审时序/死锁风险），或进一步做
  USB 协议/电源级定位（MCU 假死原因）；成本是内核构建安装 + 多轮睡眠验证，且根因修复不确定。
- 状态：**暂缓，不在当前排期**；推进前先评审代价、收益与验证计划。

---

## 4. Android 容器（Waydroid）/ QQ 平板登录（低，未开始）

- 现状（2026-11-24）：内核已启用 `CONFIG_ANDROID_BINDERFS=y`（见 `kernel/README.md`「Waydroid」），
  Waydroid 的前置已就绪；Waydroid 容器与 Android 镜像**不随包**。
- 背景：QQ 多端规则为「手机/平板/电脑各一」，LinuxQQ 属电脑类，会和 Windows QQ 互踢；要让本机以
  「平板」身份上线，需在 Linux 里跑 Android 版 QQ（Waydroid 是 LXC 容器，共享本内核、原生 arm64）。
- 下一步：装 waydroid + arm64 GSI → 平板属性伪装（`ro.build.characteristics=tablet` 等）→ 装官方 QQ →
  验证「手机 + Windows + 本机（平板）」三端同时在线；注意腾讯的第三方客户端/改机风控。
- 验收：手机与 Windows QQ 均不被踢；`check-all.sh` 的 binderfs 项 OK。

---

## 5. 加速度计 mount matrix 全 0 → 方向回退单位矩阵（中，2026-11-26 发现）

- 现象：`sensors/scripts/sensor-status.sh` 报
  `iio-sensor-prox: Mount matrix provided by firmware is all 0, falling back to identity matrix!`；
  `AccelerometerOrientation` 仍能给出 `right-up`，但方向映射实际依赖"单位矩阵"回退，
  **旋转/合盖方向可能与物理方向不符**。
- 与"唤醒后方向乱跳"的关系：方向乱跳还可能来自平板模式 SW_TABLET_MODE 被误脉冲翻转（独立线索，
  见 `tablet-mode/elish-keyboard-detect.py` 的 resume 抑制逻辑）；本条只解决"映射矩阵"这一半。
- 下一步：
  1. 从 Android 侧读该加速度计的 `mount_matrix`（或 device tree 里加速度计节点的 `mount-matrix`）；
  2. 在 SLPI/hexrpc 传感器配置或 DTS 中补上真实三轴映射；
  3. 核对 libssc/udev 是否覆盖了矩阵（`/sys/bus/iio/devices/*/mount_matrix`）。
- 验收：`mount_matrix` 非全 0；屏幕四个方向与物理方向一致；合盖/开盖方向正确。
- 附注（2026-11-26）：SLPI **早期固件加载必然失败**——`/lib/firmware/qcom/sm8250/xiaomi/elish/slpi.mbn`
  是指向 `/run/sensor-fw/slpi.mbn` 的软链，开机早期该文件还不存在，由 sensors 服务在 ~13.6s 补载。
  **这是设计如此，不修**（`sensor-status.sh` 里的 `AUTO_BOOT=no` 属预期）。

---

## 明确不做（评估过，不作为 TODO）

- **GNSS 按需启动/懒连接**：不做。`airoha-gnssd` 常开成本约 50–70 mW（≈电池 3–5%/天，实际休眠更低），
  懒连接方案约 100 行 C + 4 个 unit，收益上限仅此，且 GeoClue/gnome-shell 是否常连不确定。
- **Hi556 彩色/深度/3A 用户态**：5MP 彩色 Bayer（SGRBG10），Android 侧作 depth；分辨率/用途不适合彩色，
  驱动/RAW10 已验证（2592×1944@~30fps、节点并入 DTB），继续做需要闭源 CAMX/CHI 栈，暂不投入。
- **硬件/上游限制**（详见 [`HARDWARE-STATUS.md`](HARDWARE-STATUS.md) §2/§4）：前摄固定焦点；
  前后摄不能同时出流；PMIC RTC 无后备电池；额外霍尔不可用；5G 版本不存在；
  dmesg 噪音（DPU frame event overflow / GPU cooling）；传感器 PD 偶发静默卡死（约 1/14 开机，
  SLPI/PD 固件侧，干净重启恢复）。

---

## 维护指针

- 当前硬件/驱动状态：`docs/HARDWARE-STATUS.md`（权威）；升级影响：`docs/UPGRADE-IMPACT-ALL.md`。
- 历史里程碑：`docs/HISTORY.md`；安装/校验/排障：各子包 `README`/`INSTALL` 与 `install/check-all.sh`。
