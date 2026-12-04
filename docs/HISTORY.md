# 历史记录（里程碑时间线）

> 2026-11-21 整理为简洁时间线：只保留里程碑、关键根因与结果，冗长命令、重复数字与旧指标已删除。
> 当前状态以 [`HARDWARE-STATUS.md`](HARDWARE-STATUS.md) 为准，未完成项见 [`TODO.md`](TODO.md)；
> 安装/校验/协议细节见各子包文档。文中日期为事件发生时间。

## 2026-12-03 — 内置麦克风真正打通（ADC1/AMIC1 + SWRSwitch + swr2 端口参数）

- **现象**：`arecord` 能开流，但第 1 秒起全是精确的 0（只有固定起始瞬态）；
  DAPM 全 On、MIC BIAS 上电、DPN 也「使能」，看起来一切正常。
- **根因 1**：`ADCn SWRSwitch` 没打开。它是 codec 注册 SWR TX 端口的唯一入口，
  不打开时 `active_ports=0`、codec 的 `DPn_ChannelEn=0`，ADSP 收到全 0。
- **根因 2**：swr2 的 `qcom,ports-*` 被「左移一位」（删掉首位 `0xff`）且
  `qcom,tx-port-mapping` 从 `<2 3 4 5>` 改成 `<1 2 3 4>`，codec 端口 1 的
  `offset1` 从 0 变成 1 → 仍然全 0。改回 mainline 原值后立即有数据。
- **纠错**：内置麦在 **ADC1/AMIC1**（`TX SMIC MUX0=ADC0`），不在 ADC2/INP3；
  vendor 的 `front-mic` 路径在这台机器上是空的（rms≈12，说话也不变）。
- **修复**：DTB 构建脚本显式写死 swr2 四组端口参数 + `<2 3 4 5>` 并在 `--check` 断言；
  `audio/elish-mic-setup` 增加 `ADC1 SWRSwitch=1`；文档同步。
- **验证**：冷启动后 `arecord -D default` / `pw-record` 连续非零（rms 30–370，
  说话/敲击 1000+、peak 打满），PipeWire 出现 `内置音频 (MultiMedia2 (*))`；播放不受影响。

## 2026-12-01 — A 口 QC 回滚（0018~0024）

- **结论**：A 口 QC 在 mainline 充电驱动上无法稳定工作。PMIC 复位后 SMB5 的 HVDCP 握手再也无法完成：
  `APSD_RESULT` 恒为 `OCP`、`APSD_STATUS` 无 `QC_CHARGER_BIT`、`CMD_HVDCP_2` 写 `FORCE_9V` 读回 0，
  冷启动/拔插/低电量（25%）均复现。即使用 11-30 能出 8.56V 的同一份 0018 配置、或 11-30 当时的
  `#5` 内核，也无法再触发 9V。硬件本身正常（Android 下同一头/线可 9V）。
- **处置**：回滚 QC 补丁 `0018/0019/0021~0024`，恢复 pre-QC 的充电驱动；保留 `0020`（bq2597x 泵
  仅 VBUS≥6.5V 启用，5V 下不拖累主充，9V/PD 仍正常）。A 口恢复普通 5V 充电（实机确认正常）。
- **教训**：主线上仅开 `HVDCP_EN` 等寄存器位补不出下游 `qpnp-smb5` 的 HVDCP 状态机；整体移植
  （voter/revid/bus/usbpd 等依赖 + OEM 定制剥离）是数周级工程。

## 2026-11-30 — A 口 QC 20W、RT 组调度/keyd、控制台静音与启动方向修复

- **A 口充电头 20W（QC）**：`0018-smb5-hvdcp-apsd-retry.patch` 在
  `USBIN_OPTIONS_1_CFG` 打开 `HVDCP_EN | HVDCP_AUTONOMOUS_MODE_EN | HVDCP_NO_AUTH_QC3`，
  PMIC 会主动和 QC2.0/3.0 头做 D+/D- 握手。倍思 BS-QC3CN001 实测 VBUS 8.56V、
  电池侧 ~18.7W（输入 ~20W），`Apsd not ready` 0 次。`usb_type` 仍显示 DCP、
  `tcpm-source-psy` 仍 5V 是正常的（QC 不经过 TCPM）。
- **RT 组调度 / keyd**：`config-used-6.18.44` 增加
  `CONFIG_RT_GROUP_SCHED_DEFAULT_DISABLED=y`。此前 cgroup v2 下 service cgroup 没有
  RT 带宽，root 的 `sched_setscheduler(SCHED_RR)` 也 EPERM，keyd 2.6.0 启动即
  `exit(255)`。关闭 RT 组调度后 keyd 与 rtkit 音频恢复；代价是失去 per-cgroup RT 配额，
  全局仍有 `sched_rt_runtime_us=950000` 限流，必要时可用 `rt_group_sched=1` 重新启用。
- **控制台静音**：`install/quiet-console.sh` 不再整行覆盖 `extraargs`，只追加
  `loglevel=3 vt.global_cursor_default=0`；`--rollback` 只删这两项，保留 board/用户参数。
- **pps-charger**：只认当前生效的 `[PD]`/`[PD_PPS]` 且源确实带 PPS APDO 时才升级/保活；
  A 口 DCP 不再被反复写 `online=2`，`EOPNOTSUPP` 刷屏消失。
- **开机方向**：`elish-keyboard-detect` 冷启动（uptime<180s）**不发布**
  `COLD_BOOT_STATE` 猜测（`/run/elish-keyboard-present` 不存在），
  `elish-tablet-mode-switch` 的 `auto` 模式回退到霍尔/盖子开关；第一次 GPIO83 脉冲或
  键盘按键后才发布真实状态。修复“键盘接着开机却先闪平板模式、按第一下键再转回”的方向
  跳动。注意：USB `Xiaomi Pad Keyboard` 节点即使没接键盘也存在，不能拿它当插入判据。
  `elish-tablet-mode-switch` 的 15s grace 是按 **boot uptime** 算的，图形目标启动时
  早已超过 15s，防不住这次抖动；真正的修复是冷启动不发布猜测。
- **已知限制**：SSC 固件 `mount_matrix` 全 0（启动会看到 iio-sensor-proxy 的 fallback 日志），实际自动旋转方向由
  `sensors/systemd/udev/81-libssc-xiaomi-elish.rules` 的 `ACCEL_MOUNT_MATRIX` 提供；换机型/方向不对时改该矩阵。
- **可选 Venus VA-API 组件**：新增 `venus/`，复用
  `scx110a/qcom-va-driver-venus` v1.1.2（源码不随包：安装时下载 release `.deb` 或
  `--from-source` 构建）；一键器 `--with-venus`；`vainfo` 显示 H.264/HEVC/VP9 解码与
  H.264/HEVC/VP8 编码；FFmpeg 用 VA-API，不用 `v4l2m2m`。

## 2026-11-27 — sudo 指纹“不可用”根因修复 + bioauth 交互优化

- **根因**：`goodixqsee` 在 mismatch/质量错误后只把 `armed` 清掉，既不发
  `AUTHENTICATE_FINISH` 也不发 `CANCEL`，TA 留在 armed 状态；bioauth 每 ~3 s
  自动重试，下一次 `AUTHENTICATE`/`IRQ` 撞上坏状态，TZ 返回 `-22`，整个 TA 需
  重载。实测本次 boot 73 次指纹尝试中 8 次 `unavailable`（11%），其中 5 次
  发生在 mismatch 后 3–4 s；8 次都对应 `scm call failed -22` + loader 重载。
- **驱动修复**：mismatch 后显式 `CANCEL`；`QSEE invoke` 错误带命令号
  （1010/1016/1086）；armed 后上报 `FP_FINGER_STATUS_NEEDED`，fprintd 暴露
  `finger-needed`，bioauthd 据此给 UI 发 `fingerprint_armed`。另外在
  AUTHENTICATE 前 `drain_pending_irq()`，丢弃 bring-up 期间早按手指锁存的
  IRQ 边沿（这是 11:41 首次真实复测仍出现 `cmd 1016` 的直接原因）。
- **bioauth 交互**：新增“正在准备指纹传感器…”阶段（daemon ready 事件 +
  2 s 回退），避免 loading 时按指纹被吞；`使用指纹`重试清掉旧的红色
  “指纹不可用”；sudo 卡片显示被授权的命令行（仅 sudo/sudo-i，2 行截断，
  不写日志）。
- **恢复**：bioauthd 对首次 device-error 静默重试一次（等 watchdog 重载
  loader），仍失败才显示“指纹不可用”。
- **GDM 锁屏**：`pam_fprintd` 默认 `max-tries=3 timeout=30`，一次 mismatch 后
  worker 继续占 fprintd，GDM 新 worker 收到 `Device was already claimed`；
  曾改为 `max-tries=1 timeout=10`，但一次 mismatch 就 `PAM_MAXTRIES`，
  GDM 立即显示“达到最大次数”；现回退为 `max-tries=3 timeout=20`。
- **common-auth 的第二个 Claim 源**：`libpam-fprintd` 的 `pam-auth-update`
  profile 把 `pam_fprintd.so max-tries=1 timeout=10` 加进 `common-auth`，
  于是 `gdm-password`/login/su 也会 Claim 传感器，和 `gdm-fingerprint`
  互抢；16:16 的 `Device was already claimed` 即由此放大。已
  `pam-auth-update --disable fprintd`，`common-auth` 只留密码回退。
- **2026-11-30 65h 没电/休眠恢复**：设备没电后从休眠镜像恢复，仍用 11-27 的
  fprintd 进程；TA 会话失效，bring-up 报 status 1001，随后 GDM Claim 冲突。
  既有的 systemd-sleep hook 没有执行（`fp-resume.log` 无记录）。
  `fp-ta-watchdog` 现在：用 wall-clock/`/proc/uptime` 跳变（阈值 60 s）检测
  恢复；日志过滤改为 `_COMM=fprintd`；遇到 bring-up 1001 重启 fprintd +
  loader；Claim 冲突只记录、不再自动重启 fprintd（避免 GDM worker 雪崩，
  由 `pam_fprintd` 自身 3 次重试处理）。
- **验证**：libfprint goodix-qsee-proto/fpi-* 测试通过；bioauth 13 个单测、
  10 个 TTY e2e、关键 GUI e2e（含命令行显示、不可用重试清红字）通过。
  上机安装脚本：`fingerprint-fix/deploy.sh`（含备份/回滚）。

## 2026-11-24 — 指纹内核级根治：QSEE staging 预分配 + TEE shm 压缩重试

- **根因**：`qseecom_tee` 的用户缓冲是普通内核内存，每次打开设备用
  `alloc_pages_exact(size, GFP_KERNEL|__GFP_ZERO)` 现要连续块；Waydroid 常驻下内存碎片化，
  order-7（512 KiB）分配偶发失败 → `pool-fprintd: page allocation failure` +
  `QSEE invoke: 无法分配内存`。
- **驱动改动**：`kernel/qseecom/core.c` 在 probe 时**预分配并常驻**一块 512 KiB staging reserve，
  TEE shm 分配失败时直接借用；`drivers/tee/tee_shm.c` 的 `tee_dyn_shm_alloc_helper` 改为
  `__GFP_RETRY_MAYFAIL` + 5 次重试（不依赖不可导出的 `compact_node`）。
- **实测（2026-11-24 19:35 重启）**：dmesg `qcom_qseecom_tee: staging reserve 512 KiB preallocated`，
  `pool-fprintd` 失败 0 次，fprintd 正常。
- **后续**：验证稳定后可移除 `fprintd --no-timeout` 常驻、唤醒钩子的 order≥7 等待、
  `sysctl.d/99-elish-fp.conf` 的 min_free 等 workaround（TA watchdog/loader、唤醒重启 fprintd 保留）。
- **Armbian 补丁 0063**：对 6.18.44 已过时（主线已用 `bind_count` + attach/detach 新模型），
  不应用，原因见 `kernel/ARMBIAN-BASELINE.md`。

## 2026-11-24 — 指纹 TA bring-up 失败（QSEE 缓冲池碎片）+ fprintd 常驻

- **现象**：指纹突然不可用，fprintd 报 `Goodix QSEE bring-up command 1005 failed: status 1001`。
- **原因**：TEE carveout 是专用内存，但 `qseecom_tee` 打开设备时还要在**普通内核内存**里分配
  `order:7`（连续 512KB）缓冲池（`pool-fprintd`，`qseecom_tee_pool_alloc`）。Waydroid 运行下
  5.4 GiB 内存只剩 ~116 MiB、`buddyinfo` 的 order-7 为 0，分配失败导致 TA 会话进入坏状态。
- **免重启恢复**：`echo 1 > /proc/sys/vm/compact_memory` 腾出高阶块 → `systemctl restart
  qsee-app-loader@gfenu` → `systemctl restart fprintd`；实测恢复指纹。
- **长期修复**：新增 `fprintd.service.d/70-keepalive.conf`（`ExecStart=... --no-timeout` +
  `WantedBy=multi-user.target`），fprintd 开机即启动并常驻，TEE 缓冲池开机分配后一直持有，
  避免内存碎片化后重新分配失败；`verify-fingerprint.sh` 增加对应检查。
- **睡眠/唤醒回归（常驻带来的新问题）**：fprintd 跨 suspend 保持 TEE/netlink 会话，唤醒后首次验证
  报 `Cannot run while suspended`，`goodix_fp_spi` 还会每 20 ms 刷 `failed to send netlink event
  to user space: -11`。修复：post-resume 钩子在 +1s 先 `compact_memory` 再**同步重启 fprintd**
  （赶在锁屏 GDM claim 之前），然后照旧在 +4s 跑 `--ensure-loader`；实测唤醒后首次指纹解锁成功，
  netlink 刷屏消失。
- **唤醒后 QSEE 池分配失败（内存碎片）**：`pool-fprintd: page allocation failure: order:7` +
  `QSEE invoke: 无法分配内存`。钩子改为**先等 `/proc/buddyinfo` 出现 order>=7 块再重启 fprintd**
  （最多 10s，边等边 compact）；`/etc/sysctl.d/99-elish-fp.conf` 增加
  `vm.min_free_kbytes=131072`、`vm.compaction_proactiveness=60`、`vm.extfrag_threshold=100`。
  根治需改内核 qseecom 驱动为开机预分配/走 reserved-memory，属后续工作。

## 2026-11-24 — 平板模式增强：pogo 键盘拔插检测（GPIO83）

- **背景**：磁吸霍尔不可靠；希望用键盘拔插联动平板模式。厂商 DTS 里 pogo 键盘带
  `xiaomi-keyboard,in-irq-gpio = <&tlmm 83>`（还有 `rst-gpio 141` / `vdd-gpio 127`）。
- **实测结论**：GPIO83 平时为高，**拔插瞬间产生一个 ~1 ms 低脉冲**（打字/空闲无脉冲）；
  电平不随拔插翻转，且 USB 侧始终不产生 disconnect（这是 mainline port 上看不到键盘移除的原因）。
- **实现**：新增 `elish-keyboard-detect` 服务（`gpiomon` 捕获脉冲 → 翻转状态 →
  `/run/elish-keyboard-present`，状态持久化到 `/var/lib/`）；`tablet_mode=auto` 改为**键盘优先**
  （检测服务不在时回退霍尔）；`elish-tablet-mode` 按键盘状态发布 `SW_TABLET_MODE`。
- **验证**：13:17:48 拔 → `keyboard_present=0` → `SW_TABLET_MODE=1` → Waydroid `show_ime=1`；
  13:18:01 插回 → 全部回 0。SW 当秒生效，IME 约 2 s（watcher 轮询）。
- **注意**：脉冲翻转法在“服务停过且期间拔插”或“唤醒复位”时可能错位，可用
  `elish-keyboard-detect --set 0|1` 校准、`--status` 查看。
- **厂商驱动源码**：`elish-r-oss` 的 `drivers/input/misc/xiaomi_keyboard/xiaomi_keyboard.c` 证实其也是
  IRQ 上升沿翻转（初值 0，无电平/I2C 绝对探测），并 `sysfs_notify` 给 MIUI 框架。
- **初始状态**：实测 USB 始终枚举、GPIO83 电平恒高、GPIO46 被 gps-ldo 占用、I2C 0x4c 不可达、
  霍尔不随拔插变化；因此冷启动默认“未连接”(0)，运行中重启沿用持久化状态。
- **输入校准**：监听 `Xiaomi Pad Keyboard` 的 evdev 键盘事件，任何按键都强制校准为“已连接”
  （本机键盘无触摸板，Mouse/Pad 幻影接口不监听）；配合拔插脉冲翻转，错位最多持续到第一次按键。
- **唤醒方向乱转修复**：resume 时 pogo 键盘 USB 重枚举会在 GPIO83 打脉冲，检测器误翻
  `present=0` → 平板模式助手置 `SW_TABLET_MODE=1`（自动旋转开），叠加加速计重初始化
  （`iio-sensor-proxy` 重启）导致屏幕乱转两下。检测器改为**处理脉冲前先查
  `/sys/power/suspend_stats/success`**，唤醒后 8 秒内忽略脉冲并重扫输入节点，且 evdev
  `ENODEV`（重枚举）不再崩溃。实测唤醒后屏幕方向稳定。
- **注意**：拔着键盘唤醒**同样**有重枚举脉冲（幻影 USB 设备每次唤醒都会重枚举），因此该脉冲
  **不能**作为“唤醒后键盘是否接着”的判据。
- **开机方向抖动（2026-11-30 修正）**：`tablet_mode_switch` 的 15 秒 grace 是按 boot
  uptime 算的，图形目标启动时通常已超过 15 秒，实际防不住首次抖动；现在由
  `elish-keyboard-detect` 冷启动不发布猜测、`auto` 模式回退霍尔开关解决
  （见 2026-11-30 条目）。
- **唤醒时钟差识别**：`suspend_stats` 在唤醒后半段才更新，第一个唤醒脉冲会漏网；改用
  wall/monotonic 时钟差（挂起时 monotonic 停走）在事件处理前识别唤醒并忽略脉冲，
  实测唤醒不再误翻 `SW_TABLET_MODE`。
- **冷启动默认**：优先按 pogo 键盘的 USB evdev 节点判断（`Xiaomi Pad Keyboard` 存在=接着，
  开机直接保持笔记本模式，不再先闪一下平板模式/自动旋转）；节点不存在时才用
  `/etc/default/elish-keyboard-detect` 的 `COLD_BOOT_STATE=detached|attached` 兜底。
  开机 10 秒内忽略 USB 重枚举脉冲，避免幻影设备误翻状态。
- **打包**：新增 `utils/waydroid/` 子包（watcher + systemd + install/uninstall/verify + README）；
  watcher 优化为空闲只读 evdev、仅状态变化时调 `waydroid shell`（实测 CPU 931ms/10s → 1ms/10s）。

## 2026-11-24 — 内核启用 binderfs（Waydroid / Android 容器前置）

- **背景**：QQ 多端规则是「手机 / 平板 / 电脑」各一个；LinuxQQ 上报为电脑类，会和 Windows QQ 互踢。
  想让本机以「平板」身份上线，需在 Linux 里跑 Android 版 QQ。Waydroid 是 LXC 容器（共享本内核、
  原生 arm64 执行，不是虚拟机），唯一的内核前置是 binderfs。
- **变更**：`kernel/config-used-6.18.44` 启用 `CONFIG_ANDROID_BINDERFS=y`；`kernel/build-and-install.sh`
  配置校验、`install/check-all.sh`（新增 4d 项）与 `kernel/README.md`「Waydroid / Android 容器」同步；
  `README.md` / `README.en.md` 状态表与已知限制、`MANIFEST.md`、`docs/TODO.md` 更新。
- **行为变化**：开 binderfs 后 `drivers/android/binder.c` 不再创建静态 `/dev/binder`、`/dev/hwbinder`、
  `/dev/vndbinder`（该逻辑只在未开 binderfs 时执行），改由 `mount -t binder binder /dev/binderfs` 提供；
  本包组件不依赖这些节点（`/etc` 无引用，无 adb）。
- **构建验证**：`/var/tmp/kbuild-src`（6.18.44 + 本包补丁）全量 `make ARCH=arm64 -j8 Image modules`
  通过；`Image` 50.2 MB / `vmlinux` 478 MB，`nm vmlinux` 可见 `init_binderfs`、`binderfs_fill_super`、
  `binderfs_dev` 等符号，`Image` 内含 `binderfs_*` 字符串；内核版本 / `LOCALVERSION` 不变
  （`6.18.44-current-sm8250`），模块 ABI 不受影响。
- **安装与启动槽（重要修正）**：`build-and-install.sh` 原流程只编译、不安装 Image，而
  `update-boot-image.sh` 走系统 hook 打包的是 `/boot/vmlinuz-$KVER`，导致首次 `--write-boot` 实际写回的
  是旧内核。已新增 **step 5b**（备份旧 `vmlinuz` → `cp arch/arm64/boot/Image /boot/vmlinuz-$KVER` →
  `cmp` 校验）并重跑：boot_b 镜像 51,302,400 B，解包 boot 镜像 gzip 段得到内核 sha256
  `5750b2f2…`，与构建产物一致；`/boot/vmlinuz` 已替换并校验。旧 `vmlinuz`/boot 镜像备份在
  `/root/elish-kernel-fix-*/` 与 `/root/elish-kernel-backup-*/`。
- **补丁状态判定**：新增 `kernel/patch-lib.sh`（正向 dry-run → 反向 dry-run → 新增行命中 ≥70% 三态），
  `build-and-install.sh` 与 `compat-check.sh` 共用；增量树里 0010/0011/0014 由 WARN 改为
  “已应用（上下文漂移，命中 58/67、55/70、68/69）”，真正缺失的补丁仍会 WARN（已用伪造补丁反向验证）。
- **重启验证（11-24 11:53）**：新内核 #23 正常启动；`CONFIG_ANDROID_BINDERFS=y`、`/proc/filesystems` 出现
  `binder`，静态 `/dev/binder*` 不再创建（upstream 行为）；fastrpc/TEE/goodix/GNSS 设备与 SLPI 启动正常，
  `install/check-all.sh` **全部通过**（binderfs 项 OK；`/dev/binderfs` 未挂载属预期，Waydroid 启动时自行挂载）。
- **pps-charger 自检误报修正**：非 root 运行 `verify.sh` 时 `python3 -m py_compile` 会尝试写
  `/usr/local/sbin/__pycache__` 而失败 → 误报“Python 语法错误”；改为内存 `compile()` 检查。
- **未做**：Waydroid 容器与 Android 镜像不随包、未验证。

## 2026-11-22 — pogo 键盘唤醒 HID 假死：用户态自动复位（默认组件 `pogo/`）

- **现象**：s2idle 唤醒后 pogo 键盘（USB `3206:3ffc`）完全无输入；USB 设备仍在、`lsusb` 正常，
  但按键/触摸板没有 input 事件；物理拔插或重启才恢复。
- **根因修正**：此前认为“host USB PHY fast-resume 不重初始化”。2026-11-12 实验 A（关闭
  `a800000.usb` 的 wakeup，强制 `dwc3_core_exit()` + `dwc3_core_init_for_resume()`）唤醒后键盘
  仍无输入；`authorized` 0→1 / `USBDEVFS_RESET` 也只重枚举主机侧。真正卡住的是**键盘 MCU/HID
  侧**（设备级控制请求仍应答），只有脉冲键盘 reset 引脚才恢复。
- **修复**：系统唤醒后脉冲键盘 reset GPIO（TLMM 141）。为避免 sleep-post 内过早操作（历史 1s
  直操作曾硬死机），hook 用 `systemd-run --on-active=3s` 延迟到 USB/xHCI resume 完成后再执行：
  `/usr/lib/systemd/system-sleep/69-elish-pogo-kb.sh` + `/usr/local/sbin/elish-pogo-kb-reset`。
  未接键盘时直接跳过；配置 `/etc/default/elish-pogo-kb`，日志 `/var/log/elish-pogo-kb.log`。
- **验证**：手动脉冲两次均触发 `USB disconnect` → 重枚举（Device 002→003、003→004）并恢复按键；
  装上 hook 后手动睡/醒一次正常；另做 3 轮 `systemctl suspend` + RTC 自动唤醒，hook 每轮 +3s
  触发（devnum 7→8→9→10），无死机、键盘可用。
- **限制**：每次唤醒键盘重枚举约 1–1.5s（Device 号递增；唤醒后 3s 内打字可能丢键）。**不要**
  再用 `authorized`/`USBDEVFS_RESET`/重绑控制器（历史上重绑 `a8f8800.usb` 曾导致
  `qcom_snps_hsphy_exit` 告警、tee 卡 D、USB 瘫痪）。这是 MCU 侧问题的用户态兜底，
  以后若有内核正确修复可卸载本组件再做长睡验证。

## 2026-11-21 — s2idle 睡眠死机修复（0009）+ PD 9V 快充（0010）

- **现象**：设备偶发“睡死”——s2idle 唤醒后全系统卡死，需长按电源。
- **根因**：hexagonrpcd 阻塞在 fastrpc listener（handle=3）的 ioctl 等待；suspend 时内核 freezer 冻住该线程，
  DSP 侧文件服务请求无人应答 → frpc 超时 → SLPI `sensor_process` PD 崩溃 → recovery 的
  `qcom_scm_pas_shutdown` 卡在 EL3。
- **修复**：`kernel/patches/0009-fastrpc-listener-unfreezable.patch`（约 18 行，仅
  `drivers/misc/fastrpc.c`）：对 handle=3 的调用线程设 `PF_NOFREEZE`，freezer 跳过它。
- **验证**：打补丁内核自 2026-11-19 至 11-21 共 20 次 s2idle（含 10h47m、5h50m、5h43m、3h33m 长睡）
  0 次 PDM/fatal/crash；release #13（`SMP Sat Nov 21 10:38:33 CST 2026`，release 配置）当日 4 次
  s2idle 0 崩溃，唤醒后传感器 3.3 s / 6.0 s 恢复，开机传感器可用 20.92 s。
- **本轮 release 同步更新**：联合 DTB（已含 Hi556 节点）与 release 内核模块的安装后 sha256
  基线（见 `VERSIONS.md`）。

### PD 9V 快充与分段充电（0010–0013，同日）

- **根因**：PM8150B 的 `FAST_CHARGE_CURRENT_CFG` 从未被驱动写入，PMIC 上电默认只有 **1.5A**，
  所以 PD 9V 协商成功后电池侧也只有 1.36A ≈ 5.4W。
- **修复**：`kernel/patches/0010-smb5-fast-charge-current-vbus.patch`——USB 插入 / PD 协商 / AICL
  变化时读取 VBUS：≥6.5V（9V 档）设电池充电电流 6A，5V 档保持 1.5A，拔线恢复；VBUS 读数为 0
  时保持不变，避免 APSD/PD 重协商瞬态误降档（第一版内核 #14 踩过这个坑）。
- **实测**（release #15，PD 9V/PPS 充电器，64–66% 电量）：电池侧 **3.7–3.8A ≈ 15W**（修复前
  1.36A ≈ 5.4W），VBUS 8.73–8.75V、AICL 3.3A、电池温度 ≤40°C、无抖动。
- **提前 Full 修复（0011–0013）**：大电流下 SMB5 的 VBAT 采样被 IR 压降抬高，真实电量 ~83% 就
  `TERMINATE_CHARGE`（显示 Full 且不回充）。0011 先做“偏高就对半降流”验证可行；0012 改为按电量
  分段的 step-charging 曲线（<70% 6A、70–80% 4A、80–88% 2.5A、88–93% 1.5A、93–97% 1A、≥97% 0.5A）；
  0013 修正把 `BATT_GT_FULL_ON`（正常模式标志）当异常的问题。release #18 实测：89–92% 仍持续充电
  （1.5A/0.75A 档），不再提前报 Full。
- **QC 高电量停充修复（0019，2026-11-30）**：16:19–16:21 日志显示 90% 时 FCC 先 1.5A，
  10 秒后 `vbat-high` 降到 750mA，再降到 500mA；此时电池 `current_now=-0.10A`，
  `pm8150b-charger` 仍报 Charging，但输入只有 ~0.3A，净放电。根因是 90% 时
  `VBATT_GTET_INHIBIT` 已因 IR 压降置位，0011/0012 的 `vbat-high` 兜底每 10s 对半降档，
  把 `soc-step` 的 1.5A 覆盖到 500mA，低于系统负载。0019 改为仅在 SoC 读不到
  (`band < 0`) 时才用 `vbat-high`；SoC 已知时完全按 `soc-step`（90–93% 1.5A）。
  新内核已写入 boot_b，待重启验证。
- **泵 5V 误开（0020，2026-11-30）**：重启到 0019 内核后 FCC 不再掉到 500mA，但 QC 输入仍只有
  4.5V/0.3A，电池在 -0.1A 与 +0.1A 间摆动。读 bq2597x master `Reg[0C]=0xC7`（CHG_EN=1）：
  5V VBUS 下 2:1 泵输出仅约 2.5V，根本不能给 4.3V 电池充电，还会拖住 SMB5。0020 改为只在
  `VBUS >= 6.5V` 时启用泵，5V 档完全交给 SMB5 主充；已写入 boot_b，待重启验证。
- **QC 9V 允许缺失（0021，2026-11-30）**：0020 重启后泵已关闭、FCC 1.5A，但重新插拔 QC 头
  仍只有 4.52V/0.31A。检查发现 SMB5 的 `USBIN_ADAPTER_ALLOW_CFG`（0x360）从未被驱动写入，
  默认只允许 5V；`HVDCP_EN` 即使打开，PMIC 也不会请求 9V。0021 将允许值设为
  `5V_OR_9V_TO_12V`（7），让 A 口 QC 真正能升到 9V；已写入 boot_b，待重启验证。
- **90% 以上回退 5V 主充（0022，2026-11-30）**：用户指出关键事实——**没有 QC 快充支持时，
  同一个 A 口 QC 头也能充到 100%**。说明问题不是协商，而是 90% 以上设备仍停在 HVDCP 模式，
  9V/泵退出后主充只拿到 5V/0.3A；慢充从不进 HVDCP，所以正常。0022 在 SoC≥90% 时关闭
  HVDCP、`USBIN_ADAPTER_ALLOW_CFG=5V`、`FORCE_5V` 并重跑 APSD，回到旧内核的 5V 主充路径；
  低于 88% 再恢复 QC。已写入 boot_b，待重启验证。
- **低电量恢复仍 5V（0023，2026-12-01）**：夜间掉到 73% 后插回 QC，日志有
  `SoC below 88%: QC HVDCP restored`，但 VBUS 仍是 4.3–5V、只有 ~0.44A。原因是恢复路径
  只重新打开 HVDCP/清 FORCE_5V，没有向充电头重新请求 9V；QC 头保持 5V 契约。0023 在恢复时
  同时置 `FORCE_9V`（并清 `FORCE_5V`），强制 QC 头回到 9V；已写入 boot_b，待重启验证。
- **首次低电量仍 5V（0024，2026-12-01）**：重启到 #10 后在 74% 插入 QC，仍是 4.36V/0.43A。
  原因：`qc_5v_fallback` 初始为 false，0023 的恢复分支不会执行；只有从 90% 降下来才会强制 9V。
  0024 在首次 `taper_band < 0`（开机/插拔后的第一轮）且 SoC<88% 时也调用恢复逻辑置
  `FORCE_9V`；已写入 boot_b，待重启验证。
- **PPS 服务高电量修复（同日）**：`tcpm-source-psy/usb_type` 在本内核是
  `[C] PD PD_PPS`，旧代码取方括号里的 `C` 当活动类型，服务因此从不激活 PPS；
  且 `SOC_MAX=88` 会在 90% 前退出。现在显式识别 `PD_PPS`/`PD`，90% 以上保持
  PPS 并把电流限制到 1A，97% 后才回退固定档；TCPM 日志缺 APDO 行时用 1A 保守尝试。
- **后续**：驱动层温控（泵+FCC）、5V DCP 电流上限、66W 私有协议见 `TODO.md` §1。

### bq2597x 并联快充与 PPS 11V 实验（0014–0015 + pps-charger，同日）

- **并联泵启用**：mainline 里两块 `bq2597x`（master/slave）一直 `present=0`。根因是 probe 时
  `tcpm-source-psy` 可能还没注册，原驱动只查一次就永久放弃；notifier 里还有 30 秒 `msleep` 会阻塞
  power_supply 回调。`0014` 改为后台每秒重试 + delayed work，`present` 变 1；`0015` 按 SoC 门控
  （≥96% 关泵防过充，每 30s 复查）。9V 固定档下电池侧从 ~15W 提到 **~18–20W**。
- **PPS 实验**：给 DTB sink PDO 增加 PPS APDO（3.3–11V/5A）后，TCPM 可协商 11V/3A、11V/4.5A、9V/5A；
  最初发现本机 100W PD 头在 PPS 契约建立约 **13 秒**后主动发 Hard Reset（TCPM `Received hard reset`）。
- **keep-alive 突破（同日深夜）**：这个 13s 复位是充电头的 **PPS 看门狗**——每 **≤8 秒重发一次当前
  PPS 请求**即可稳定保持；另外每次重协商后要重设 SMB5 输入限流（ICL=3A），否则充电会掉到系统负载。
  实测 11V keep-alive 连续 2 分钟零复位，11V 分档后 50–56% 电量电池侧 **~20.5W**
  （固定 9V 约 18.9W，+8%）；短测 11V/4A 可达 23.5W+，电池温度约 40°C。
- **高电量退出（2026-11-22 凌晨）**：实测 ~90% 时 SMB5 会提前报 `Full`（浮充电压先到），若继续 11V PPS 电量会卡住；
  服务改为 **≥88% 或 SMB5 报 Full 就退出 PPS**，回到 9V 固定档由 SMB5 涓流到 100%（已实测 90→91% 继续上升）。
- **结论**：标准 PPS + keep-alive 可用（受温度限制，41.5°C 回退固定档）；原厂 66W 仍需要
  11V/6A 私有协议 + 双泵协同。受控服务 `pps-charger/` 作为可选组件（`--with-pps-charger`），
  安装后默认启用。
- **观测**：9V 下电池温度 40°C 左右；满电时泵会被 0015 关闭；11V 时 25W 会让电芯很快到 42°C。
- **满电状态修复（0016）**：`bq27xxx_battery` 原来先看 `FC` 满电标志再看电流方向，导致 100% 拔线后
  仍报 `Full` / 显示充电图标；改为放电（电流为负）优先报 `DISCHARGING`，充电到 100% 仍正常显示 `FULL`。

### 唤醒慢与电源键连按（0017，2026-11-22 凌晨）

- **现象**：s2idle 唤醒很慢，用户连按电源键，屏幕亮一下又灭。
- **日志**：唤醒本身 ~2.3s（systemd-suspend 完成），但触屏 `nvt_ts_resume` 每次都重下固件
  （320–350ms，偶有失败重试）、传感器 worker 要 3.2–6.1s（加速度计 0.1–2.9s + 重启 iio claim）、
  音频 DSP 初始化 + libinput 828ms 延迟；连按电源被 logind 当成反复 suspend（看到 2–6s 间隔的多次 entry/exit）。
- **修复**：`0017-pwrkey-post-resume-grace.patch` 在 resume 后 6 秒内丢弃电源键事件（模块参数可调），
  实测唤醒后连按不再灭屏、9 秒后按电源正常睡眠。
- **后续可优化**（未做）：触屏 resume 固件下载快路径、传感器 worker 减少一次 iio 重启。

### 控制台静音（2026-11-21 晚）

- 注销时 GDM 切 VT，cs35l41 功放 DSP 关闭超时（-110）打出 18 条 error，console 一直露在屏幕上；
- `/etc/sysctl.d/99-elish-quiet-console.conf`：`kernel.printk = 3 4 1 7`（console 只留 crit/alert/emerg，
  journald 不变）；
- `/boot/armbianEnv.txt` 的 extraargs 追加 `loglevel=3 vt.global_cursor_default=0` 并重建启动槽：
  开机 splash 前的早期 error 也不再显示（panic 仍显示）；重建脚本 `install/quiet-console.sh`，可 `--rollback`。

## 2026-11-20 — 闪光灯误闪修复 / 可选手电筒 / Hi556 RAW 打通

- **flash-led（默认组件）**：修复每次开机 Plymouth 阶段后摄闪光灯误闪——Armbian
  `armbian-led-state-restore.sh` 对 default-on LED 的 workaround 会短暂点亮 flash 类 LED；
  用 wrapper（过滤 flash 类 stanza）+ systemd drop-in 解决，不改 Armbian 包文件；实测 `white:flash`
  LED 事件 2→0。
- **torch（可选，默认不装）**：GNOME 46 控制中心手电筒开关 + `torch` CLI，走 logind
  `Session.SetBrightness("leds","white:flash",N)`，普通用户可用。拍照闪光 `flash_strobe` 仍不支持
  （内核未开 `CONFIG_V4L2_FLASH_LED_CLASS`）。
- **Hi556 stage2**：RAW10 2592×1944 SGRBG10 @ ~30fps，checker test pattern 通过；随后合并进单一联合
  DTB（模型级，含 Hi556 节点）。原“PM8150A L1/L2 被 USB 占用”纠正为 **DTS 缺 `ldoc2` 节点**。

## 2026-11-23 — TZ 专用 reserved-memory（彻底解决 TA 的 CMA 碎片）

- 联合 DTB 新增 32 MiB `tz-ffi@93000000`（`shared-dma-pool`, `no-map`），并给
  `/firmware/scm` 加 `memory-region`。`qcom_tzmem` 的 9 MiB TA 从该专用 coherent
  pool 分配，不再与相机/Venus/页缓存争全局 CMA；根因上消除 `__cma_alloc -16`。
- 代价 32 MiB RAM；DTB sha256 `6d1cb494…`，只新增 1 节点 + 1 属性，L10C 已还原，
  `verify-combined-dtb.sh` 通过。
- **2026-11-23 08:24 重启验证**：内核 `Reserved memory: created DMA memory pool at
  0x93000000, size 32 MiB`；`qcom_scm ... assigned reserved memory node tz-ffi@93000000`；
  当时 `CmaFree` 仅 **5.6 MB**，TA 仍成功 `loaded 'gfenu' as app 4`，fprintd 打开正常。
  说明 TA 的 9 MiB 已完全走专用 pool，不再依赖全局 CMA。

## 2026-11-23 — 睡眠唤醒后 20s“假死”修复（fp-resume 不再抢传感器 + touch-fix 解锁后执行）

- **现象**：长睡唤醒后系统冻住约 20 秒；指纹解锁失败，最后用密码解锁。
- **根因链**：
  1. 唤醒后 GDM 锁屏正要用指纹解锁（fprintd claim 传感器）；
  2. 自动 `70-goodix-fp-resume.sh` 在 +4s 跑 `fprintd-verify` 探测，先抢到传感器，
     GDM 报 `device still busy`，用户只能改用密码；
  3. 同时长睡+Firefox 触发 `68-touch-fix` 的额外 freeze；冻结 qsee-supplicant 后，
     fprintd 的 TEE 请求卡在 D 状态，内核等满 `pm_freeze_timeout`（20s）才失败退出。
- **修复**：
  - 自动 fp-resume 改为 `fp-resume-reset --ensure-loader`：只重启 watchdog、确保 loader
    在运行，**不再自动探测 fprintd**；真正的 TA 失效交给 `fp-ta-watchdog` 重载。
  - `fp-resume-reset` 保留手动 probe 模式：区分 healthy / busy（被 GDM/用户占用，不重载）/
    stale（QSEE bring-up、status 1001、scm -22）/ unknown（不盲目重载）。
  - 系统级 `68-touch-fix.sh` + 新增 `/usr/local/sbin/touch-fix-run`：先等会话解锁，
    解锁后 2s 再执行 1s freeze，避免冻结 supplicant 造成 20s TEE 卡死。
- **验证**：两轮睡眠测试；去掉自动探测后指纹**第一次即解锁成功**；touch-fix 等到解锁后
  才 rtcwake，未再出现 20s 冻结。touch-fix 部分是本机 workaround，不在包内。

## 2026-11-23 — Goodix TA 唤醒后自动恢复 / CMA 重载修复

- **现象**：s2idle 后指纹 fprintd 报 `Goodix QSEE bring-up command 1005 failed
  ... status 1001`，重启可恢复。
- **根因**：TA 会话失效需重载 loader；TA 需要 ~9 MiB 连续 CMA，长时间运行后碎片化，
  重载失败；retry wrapper 的 drop_caches/compact 又被 `ProtectKernelTunables=yes`
  限制为只读 `/proc/sys/vm`。
- **修复**：retry drop-in 改为 `ProtectKernelTunables=no`；新增
  `70-goodix-fp-resume.sh` + `fp-resume-reset`，唤醒后探测 fprintd，失效才停 loader、
  外部 reclaim 并重载；健康则不动。严重碎片化时仍需重启（本次即如此）。
  （同日下半天该自动探测改为 ensure-only，避免抢 GDM 指纹解锁；见上一条
  “睡眠唤醒后 20s 假死修复”。）
- 手动恢复：`sudo /usr/local/sbin/fp-resume-reset`。

## 2026-11-23 — GNSS 按需启停 + cold start 修复

- **根因**：s2idle 唤醒后芯片备份星历失效，`$PAIR004`（hot start）返回
  `$PAIR001,004,2`（失败），导航引擎未启动；旧 daemon 只检查 PAIR002 ACK。
- **修复**：改用 `$PAIR003*39`（cold start，ACK 0）；实机卫星数据恢复。
- **按需启停**：新增 `gpsd.socket` 依赖链、`gps-nmea-share.socket`（GeoClue 触发）、
  `gnss-idle.timer`（180 s 无客户端停止）；GNSS 不再开机常驻，节省待机功耗并避免
  长期挂着后进入坏状态。gps-nmea-share 支持 systemd socket activation（继承 fd）。
- 地铁/室内无信号时 GSV=0、无 fix 属正常。

## 2026-11-23 — GNSS s2idle 后无 fix 修复（cold start）

- **现象**：s2idle 唤醒后 NMEA 正常、GSV 有 8–10 颗星/SNR，但仰角/方位为空、GGA 无 fix。
- **根因**：芯片备份星历在 suspend 后失效，daemon 发的 `$PAIR004`（hot start）返回
  `$PAIR001,004,2`（失败），导航引擎未启动；daemon 只检查 PAIR002 ACK，未发现 004 失败。
- **修复**：`airoha-gnssd` 在 PAIR066/062/086 后改发 `$PAIR003*39`（cold start，实测 ACK 0），
  重新搜星/下载星历；已安装并重启服务。地铁/室内无信号时 GSV=0 属正常。

## 2026-11-13 — 音频修复 / 传感器启动加速 / 安全加固 / GNSS 真实定位 / 打包自动化

- **音频无输出修复**：根因是 PipeWire/WirePlumber 的 ALSA monitor 与 PulseAudio 争用唯一 PCM
  `hw:Pro,0`（PA 报设备忙、sink 永久 SUSPENDED）；用户级
  `~/.config/wireplumber/main.lua.d/51-disable-alsa.lua`（`alsa_monitor.enabled=false`，只关 ALSA 音频
  监视、保留相机 v4l2 监视）解决；实测 `paplay` 正常、PCM RUNNING，相机 PipeWire 不受影响。
- **传感器启动加速 L2+M1+M2**：`slpi-sensors` 提前启动（不再等 `multi-user.target`）+ iio 时序 +
  hexrpc 可写 sensor registry（M2，社区 0005/0006/0007 补丁）；开机到传感器可用 **79 s → 20.9 s**，
  PD registry 初始化 **35 s → 8.2 s**，`iio-sensor-proxy` NRestarts=0；可写 registry 消除 `temp.json`
  写失败重试（1570→0）。
- **安全加固**：关闭 GDM 自动登录、删除 sudo 免密，保留指纹 sudo（PAM `pam_fprintd` 8s 超时回退）
  与 GDM 指纹；相机辅助脚本去掉 `sudo -n` 依赖（改组权限/udev）。见 `HARDENING.md`。
- **GNSS 真实定位**：此前只发 `$PAIR002`，缺星座/NMEA 配置与 hot start；补发
  `$PAIR066`/`$PAIR062` 系列/`$PAIR086`/`$PAIR004`（runtime-only，**不写 flash**），室外 2 分钟内
  mode=3、12 星、GGA quality=1。
- **打包/工具**：一键安装器（turnkey/extract-all/build-userspace）、boot 槽位自动检测（不再写死
  `boot_b`）、`kernel/compat-check.sh` + `docs/KERNEL-UPGRADE-RISK.md`、`docs/DEVICE-DATA-EXTRACTION.md`、
  相机 sudo 依赖修复与 `camera/elish-camera/verify.sh`。
- **系统调优（更早完成，同日收尾）**：禁用 `serial-getty@ttyS0`/`apt-xapian-index.timer`（开机
  95 s → 13.8 s）、plymouth、屏蔽键盘隐形鼠标、QQ/mihomo 原生 Wayland、WiFi 关电源管理、gjs、
  libpam-gnome-keyring、PAM 审批提权、固件精简（`/lib/firmware` 2.2G→350M）、磁盘清理 ~4.1 GB。

## 2026-11-12 — 相机全分辨率 / GNSS / 方向与唤醒 / SMB5 resume 修复

- **相机全分辨率 GPU 管线**：前 OV8856 3280×2464、后 OV13B10 4208×3120 全彩拍照/录像；
  GPU debayer（FD650 EGL/GLES）+ Venus HEVC/H.264 硬编（实测 ~30fps）；`/dev/video2`（前）/
  `/dev/video20`（后）标准 V4L2 NV12；两个原生 PipeWire `media.role=Camera` 节点，
  portal/Snapshot 实测；后摄软件 AF/AE/AWB。
- **GNSS 打通**：Airoha AG3335，QUP5 UART（`/dev/ttyHS1`，921600）+ PAIR 协议 + gpsd +
  `gps-nmea-share` → GeoClue2；此前“BROM 需 HDL_START_CMD”为误判（实为 BROM 握手 + 错误波特率）。
- **屏幕方向/平板模式**：相机方向跟随 Mutter transform（横 180°/竖 90°）；`SW_TABLET_MODE`
  驱动 GNOME 平板模式；`elish-camera-ctl orientation` / `rebuild_mode=idle|live|off`。
- **休眠唤醒传感器恢复**：sleep hook + `elish-sensors-resume`（独立 cgroup 的 worker，等加速计就绪
  后再重启 iio 让 mutter 重新 claim）；相机后端登录自启（`elish-camera-autostart`）。
- **内核补丁**：0002（LPASS pinctrl clock-timeout defer）、0004（SMB5 Type-C legacy reset +
  resume 重跑 APSD/AICL，带充电器 3 轮 suspend/resume 验证，修复 resume 后 100mA 卡死）、
  0005/0006/0007/0008（OV8856/OV13B10/CN3927V/Hi556）、指纹 QSEECOM/TEE 系列补丁。
- **被取代的路线**：曾评估 libcamera + portal 标准相机接入，最终采用自研原生 PipeWire
  `media.role=Camera` 节点方案（不依赖 libcamera/v4l2loopback 枚举）。

## 更早（包建立之前的系统调优）

- 显示/输入/通知/提权等系统级调整（plymouth、GDM 中文、`10-wifi-disable-powermanagement.rules`、
  `10-ignore-xiaomi-pad-mouse.rules`、gjs、gnome-keyring、PAM 审批弹窗等）已并入上文。
