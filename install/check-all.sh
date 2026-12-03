#!/bin/bash
# check-all.sh — 合并包总自检（内核联合 DTB + 传感器 + GNSS + 指纹 + 相机 + 闪光灯/pogo/手电筒 + apt 状态）
# 用法： ./install/check-all.sh    （root 更完整；建议 sudo）
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
FAIL=0
step(){ echo; echo "================ $* ================"; }

step "1. 联合 DTB（传感器 vmids + 指纹节点）"
"$HERE/kernel/dtb/verify-combined-dtb.sh" || FAIL=1

step "2. 传感器栈"
"$HERE/sensors/install/verify.sh" || FAIL=1

step "3. 指纹栈"
"$HERE/fingerprint/install/verify-fingerprint.sh" || FAIL=1

step "2b. GNSS 栈（Airoha AG3335）"
if [ -x "$HERE/gnss/install/verify.sh" ]; then
  "$HERE/gnss/install/verify.sh" || FAIL=1
else
  echo "  WARN  缺少 gnss/install/verify.sh"
fi

step "3b. initramfs 固件不变量（不应含 elish/slpi）"
if lsinitramfs "/boot/initrd.img-$(uname -r)" 2>/dev/null | grep -Eq 'elish/slpi(\.mbn|\.b[0-9]+)$'; then
  echo "  WARN  initramfs 仍含 SLPI 固件（运行 kernel/initramfs/install-hook.sh 修复）"
else
  echo "  OK    initramfs 不含 SLPI 固件"
fi

step "4. 摄像头栈（elish-camera 全分辨率管线）"
if [ -x "$HERE/camera/elish-camera/verify.sh" ]; then
  "$HERE/camera/elish-camera/verify.sh" || FAIL=1
else
  echo "  WARN  缺少 camera/elish-camera/verify.sh"
fi

step "4b. 后摄闪光灯开机误闪修复（默认组件）"
if [ -x "$HERE/flash-led/verify.sh" ]; then
  "$HERE/flash-led/verify.sh" || FAIL=1
else
  echo "  WARN  缺少 flash-led/verify.sh"
fi

step "4b1. pogo 键盘唤醒自动复位（默认组件；未安装则跳过）"
if [ -x "$HERE/pogo/verify.sh" ]; then
  "$HERE/pogo/verify.sh" || FAIL=1
else
  echo "  WARN  缺少 pogo/verify.sh"
fi

step "4b1a. 内置麦克风采集（默认组件；未安装则跳过）"
if [ -x "$HERE/audio/verify.sh" ]; then
  "$HERE/audio/verify.sh" || FAIL=1
else
  echo "  WARN  缺少 audio/verify.sh"
fi

step "4b2. GNOME 手电筒（可选组件；未安装则跳过）"
if [ -x "$HERE/torch/verify.sh" ]; then
  "$HERE/torch/verify.sh" || FAIL=1
else
  echo "  WARN  缺少 torch/verify.sh"
fi

step "4b3. 平板模式开关（可选组件；未安装则跳过）"
if [ -x "$HERE/tablet-mode/verify.sh" ]; then
  "$HERE/tablet-mode/verify.sh" || FAIL=1
else
  echo "  WARN  缺少 tablet-mode/verify.sh"
fi

step "4b4. PPS 快充服务（可选组件；未安装则跳过）"
if [ -x "$HERE/pps-charger/verify.sh" ]; then
  "$HERE/pps-charger/verify.sh" || FAIL=1
else
  echo "  WARN  缺少 pps-charger/verify.sh"
fi

step "4b5. Venus VA-API 硬件编解码（可选组件；未安装则跳过）"
if [ -e /usr/lib/aarch64-linux-gnu/dri/msm_drv_video.so ] || dpkg -s qcom-va-driver >/dev/null 2>&1; then
  if [ -x "$HERE/venus/verify.sh" ]; then
    "$HERE/venus/verify.sh" || FAIL=1
  else
    echo "  WARN  缺少 venus/verify.sh"
  fi
else
  echo "  SKIP  未安装 Venus VA-API（可选；sudo ./venus/install.sh 或 --with-venus）"
fi

step "4c. bioauth（可选组件；未安装则跳过）"
if [ -x /usr/local/libexec/bioauthd ]; then
  if command -v bioauth-doctor >/dev/null 2>&1; then
    bioauth-doctor --no-live 2>&1 | tail -3
    bioauth-doctor --no-live >/dev/null 2>&1 || FAIL=1
  else
    echo "  WARN  bioauthd 已装但 bioauth-doctor 不存在"
  fi
  for f in /usr/local/libexec/bioauth-ui /lib/"$(cc -print-multiarch 2>/dev/null || echo aarch64-linux-gnu)"/security/pam_bioauth.so; do
    [ -e "$f" ] && echo "  OK    $f" || { echo "  WARN  缺少 $f"; }
  done
  systemctl is-active --quiet bioauthd && echo "  OK    bioauthd active" || echo "  WARN  bioauthd 未运行"
else
  echo "  SKIP  未安装 bioauth（可选组件，默认不装）"
fi

step "4d. Android binderfs（Waydroid 前置；内核 CONFIG_ANDROID_BINDERFS=y）"
if [ -r /proc/config.gz ] && zcat /proc/config.gz 2>/dev/null | grep -q '^CONFIG_ANDROID_BINDERFS=y'; then
  echo "  OK    内核已启用 CONFIG_ANDROID_BINDERFS"
  if grep -qs ' /dev/binderfs ' /proc/mounts; then
    echo "  OK    /dev/binderfs 已挂载"
  else
    echo "  SKIP  /dev/binderfs 未挂载（Waydroid 启动时自行挂载；可 sudo mount -t binder binder /dev/binderfs 验证）"
  fi
else
  echo "  WARN  当前内核未启用 CONFIG_ANDROID_BINDERFS（Waydroid 无法启动；见 kernel/README.md「Waydroid / Android 容器」）"
fi

step "4e. RT 组调度（keyd/SCHED_RR；内核 CONFIG_RT_GROUP_SCHED_DEFAULT_DISABLED=y）"
if [ -r /proc/config.gz ] && zcat /proc/config.gz 2>/dev/null | grep -q '^CONFIG_RT_GROUP_SCHED_DEFAULT_DISABLED=y'; then
  echo "  OK    内核默认关闭 RT 组调度（cgroup v2 下 root/keyd/rtkit 可拿 SCHED_RR）"
elif [ -r /proc/config.gz ] && zcat /proc/config.gz 2>/dev/null | grep -q '^CONFIG_RT_GROUP_SCHED=y'; then
  echo "  WARN  RT_GROUP_SCHED 开启但未默认关闭；cgroup v2 下 keyd 2.6.0 会 pthread_setschedparam EPERM（见 docs/HISTORY.md 2026-11-30）"
else
  echo "  SKIP  当前内核未启用 RT_GROUP_SCHED（等价于关闭，keyd 可用）"
fi

step "4f. Waydroid 软键盘联动（可选组件；未安装则跳过）"
if [ -x "$HERE/utils/waydroid/verify.sh" ]; then
  "$HERE/utils/waydroid/verify.sh" || FAIL=1
else
  echo "  WARN  缺少 utils/waydroid/verify.sh"
fi

step "5. apt 状态（防止被升级破坏）"
for p in linux-image-current-sm8250 linux-dtb-current-sm8250 linux-headers-current-sm8250 \
         armbian-firmware-full libfprint-2-2; do
  st=$(apt-mark showhold 2>/dev/null | grep -x "$p" >/dev/null && echo hold || echo free)
  echo "  $p: $st"
done
echo "  （建议 at least hold libfprint-2-2；见 docs/UPGRADE-IMPACT-ALL.md）"

echo
[ "$FAIL" -eq 0 ] && echo "== 合并自检结论: 全部通过 ==" || { echo "== 合并自检结论: 有失败项，见上方 =="; exit 1; }
