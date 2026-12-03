#!/bin/bash
# audio/install.sh — 内置麦克风采集（WCD938x，独立 FE MultiMedia2），默认组件
#
# 安装内容：
#   /usr/local/bin/elish-mic-setup    打开采集通路（DEC0/SMIC/ADC1 + MultiMedia2 mixer）
#   /usr/local/bin/elish-mic-off      关闭采集通路（隐私/省电；不影响播放）
#   /usr/local/bin/elish-mic-record   录音包装器
#   /etc/systemd/system/elish-mic-path.service   开机应用一次采集通路
#   /etc/asound.conf                  默认 PCM：播放 hw:0,0 / 采集 hw:0,1（不存在才写）
#
# 采集走独立 FE MultiMedia2，播放照常（不像 MultiMedia1 采集时会占住播放）。
#
# 用法（root）：sudo ./audio/install.sh [--dry-run] [--yes] [--no-selftest]
# 卸载：sudo ./audio/uninstall.sh
set -euo pipefail
TAG=audio
. "$(dirname "$0")/../install/lib/common.sh"

DRY_RUN=${DRY_RUN:-0}
ASSUME_YES=${ASSUME_YES:-0}
SELFTEST=1
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=1; shift ;;
        --yes) ASSUME_YES=1; shift ;;
        --no-selftest) SELFTEST=0; shift ;;
        -h|--help) awk 'NR>1 { if ($0 ~ /^#/) { sub(/^# ?/, ""); print } else exit }' "$0"; exit 0 ;;
        *) die "未知参数: $1（-h 查看用法）" ;;
    esac
done
export DRY_RUN ASSUME_YES
need_root

A="$PKG_ROOT/audio"
BIN=/usr/local/bin
UNIT=/etc/systemd/system/elish-mic-path.service

step "0) 前置检查"
if have amixer; then
    if amixer -c 0 controls 2>/dev/null | grep -q "MultiMedia2 Mixer TX_CODEC_DMA_TX_3"; then
        log "声卡已有 MultiMedia2 采集控件（WCD938x）"
    else
        warn "没有 MultiMedia2 采集控件：确认已装带 mm2-dai-link 的 DTB（kernel/dtb/wcd938x/），并已重启"
    fi
else
    warn "找不到 amixer（alsa-utils）"
fi

step "1) 安装命令、开机服务与声卡兜底"
for f in elish-mic-setup elish-mic-off elish-mic-record; do
    run install -m 0755 "$A/$f" "$BIN/$f"
done
run install -m 0755 "$A/elish-sound-recover" /usr/local/sbin/elish-sound-recover
run install -m 0644 "$A/systemd/elish-mic-path.service" "$UNIT"
run install -m 0644 "$A/systemd/elish-sound-recover.service" /etc/systemd/system/elish-sound-recover.service
if [ -f /etc/default/elish-sound-recover ]; then
    log "/etc/default/elish-sound-recover 已存在，保留现有配置"
else
    run install -m 0644 "$A/default/elish-sound-recover" /etc/default/elish-sound-recover
fi

step "2) 默认 PCM（播放 hw:0,0 / 采集 hw:0,1）"
if [ -f /etc/asound.conf ]; then
    if cmp -s "$A/asound.conf" /etc/asound.conf; then
        log "/etc/asound.conf 已是目标内容，跳过"
    else
        warn "/etc/asound.conf 已存在且内容不同：备份为 /etc/asound.conf.bak-elish 后覆盖（如需保留请手动合并）"
        run cp -p /etc/asound.conf /etc/asound.conf.bak-elish
        run install -m 0644 "$A/asound.conf" /etc/asound.conf
    fi
else
    run install -m 0644 "$A/asound.conf" /etc/asound.conf
fi

if [ "$DRY_RUN" = 1 ]; then
    printf '    DRY: systemctl daemon-reload\n'
    printf '    DRY: systemctl enable --now elish-mic-path.service elish-sound-recover.service\n'
else
    systemctl daemon-reload
    systemctl enable --now elish-mic-path.service
    systemctl enable elish-sound-recover.service
fi

if [ "$SELFTEST" = 1 ]; then
    step "3) 自检：默认设备录音 1 秒（播放可同时进行）"
    if [ "$DRY_RUN" = 1 ]; then
        log "DRY: arecord -f S16_LE -r 48000 -c 2 -d 1 /tmp/elish-mic-check.wav + RMS 检查"
    elif have python3 && have arecord; then
        if arecord -f S16_LE -r 48000 -c 2 -d 1 /tmp/elish-mic-check.wav >/dev/null 2>&1 && python3 - <<'PY'
import math, struct, sys, wave
w = wave.open("/tmp/elish-mic-check.wav")
d = w.readframes(w.getnframes())
s = struct.unpack("<%dh" % (len(d) // 2), d[:len(d) // 2 * 2])
rms = math.sqrt(sum(x * x for x in s) / max(1, len(s)))
print("rms=%.1f peak=%d" % (rms, max(abs(x) for x in s)))
sys.exit(0 if rms > 1 else 1)
PY
        then
            log "OK  录音自检通过（非静音）"
        else
            warn "录音自检失败/静音：确认 DTB 已装、ADC1 Volume 不为 0"
        fi
    else
        warn "缺少 python3/arecord，跳过自检"
    fi
else
    step "3) 跳过自检（--no-selftest）"
fi

step "完成"
cat <<EOF
内置麦克风采集（默认组件）已安装。
- 录音：elish-mic-record -d 5 /tmp/mic.wav   或 arecord -f S16_LE -r 48000 -c 2 -d 5 /tmp/mic.wav
- 默认设备：播放 hw:0,0 / 采集 hw:0,1（MultiMedia2，独立 FE，可同时播放与录音）
- 关闭：elish-mic-off（隐私/省电，不影响播放）；开启：elish-mic-setup
- 验证：./audio/verify.sh
- 卸载：sudo ./audio/uninstall.sh
EOF
