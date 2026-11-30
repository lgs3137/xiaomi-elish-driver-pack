#!/bin/bash
# venus/install.sh — 可选：Qualcomm Venus VA-API 硬件编解码
#
# 复用 https://github.com/scx110a/qcom-va-driver-venus 的 VA-API 驱动
# （v1.1.2，MIT）。源码不随本包：默认下载该 repo release 的 arm64 .deb；
# --from-source 时 git clone + meson/ninja 构建。
#
# 用法（root）：sudo ./venus/install.sh [--dry-run] [--yes] [--no-deps]
#              [--force] [--from-source] [--ref v1.1.2] [--deb-ver 1.1.2-1]
#              [--uninstall]
# 卸载：sudo ./venus/uninstall.sh
set -euo pipefail
TAG=venus
. "$(dirname "$0")/../install/lib/common.sh"

DRY_RUN=${DRY_RUN:-0}
ASSUME_YES=${ASSUME_YES:-0}
DO_DEPS=1
FORCE=0
FROM_SOURCE=0
REF=${VENUS_REF:-v1.1.2}
DEB_VER=${VENUS_DEB_VER:-1.1.2-1}
REPO_URL=${VENUS_REPO:-https://github.com/scx110a/qcom-va-driver-venus.git}
UNINSTALL=0

while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=1; shift ;;
        --yes) ASSUME_YES=1; shift ;;
        --no-deps) DO_DEPS=0; shift ;;
        --force) FORCE=1; shift ;;
        --from-source) FROM_SOURCE=1; shift ;;
        --ref) REF=${2:-}; shift 2 ;;
        --deb-ver) DEB_VER=${2:-}; shift 2 ;;
        --uninstall) UNINSTALL=1; shift ;;
        -h|--help) awk 'NR>1 { if ($0 ~ /^#/) { sub(/^# ?/, ""); print } else exit }' "$0"; exit 0 ;;
        *) die "未知参数: $1（-h 查看用法）" ;;
    esac
done
export DRY_RUN ASSUME_YES
need_root

if [ "$UNINSTALL" = 1 ]; then
    step "卸载 qcom-va-driver"
    if dpkg -s qcom-va-driver >/dev/null 2>&1; then
        run apt-get remove -y qcom-va-driver
    else
        warn "dpkg 未安装 qcom-va-driver；若是 --from-source / ninja install 装的，请手动删除"
        warn "/usr/lib/aarch64-linux-gnu/dri/msm_drv_video.so"
    fi
    exit 0
fi

step "0) 环境检查"
if [ -r /proc/config.gz ]; then
    zcat /proc/config.gz 2>/dev/null | grep '^CONFIG_VIDEO_QCOM_VENUS=[my]' >/dev/null || \
        warn "当前内核未启用 CONFIG_VIDEO_QCOM_VENUS（本包 config-used 已含 =m；换内核后需重编）"
fi
ls /dev/video-dec* /dev/video-enc* >/dev/null 2>&1 || \
    warn "未找到 /dev/video-dec* /dev/video-enc*（检查 venus 固件/DTB；节点号每次启动可能变化）"
[ -d /lib/firmware/qcom/venus-5.2 ] || warn "未找到 /lib/firmware/qcom/venus-5.2（venus 固件）"
have curl || need_cmd curl

if dpkg -s qcom-va-driver >/dev/null 2>&1 && [ "$FORCE" = 0 ]; then
    log "qcom-va-driver 已安装；跳过（--force 重装）"
    if have vainfo; then run vainfo 2>&1 | head -8; fi
    exit 0
fi

if [ "$FROM_SOURCE" = 1 ]; then
    step "1) 从源码构建（$REPO_URL @ $REF）"
    if [ "$DO_DEPS" = 1 ]; then
        run apt-get update
        run apt-get install -y --no-install-recommends meson ninja-build pkg-config \
            libva-dev libdrm-dev libegl-dev libgles-dev libgbm-dev
    fi
    SRC="$BUILD_DIR/venus/src"
    git_checkout "$REPO_URL" "$SRC" "$REF"
    run meson setup "$SRC/build" "$SRC" -Dprefix=/usr -Dcdsp_vpp=disabled -Dvulkan_vpp=disabled
    run ninja -C "$SRC/build"
    run ninja -C "$SRC/build" install
else
    step "1) 下载并安装 release ${REF}（package ${DEB_VER}）"
    DEB="$BUILD_DIR/venus/qcom-va-driver_${DEB_VER}_arm64.deb"
    URL="https://github.com/scx110a/qcom-va-driver-venus/releases/download/${REF}/qcom-va-driver_${DEB_VER}_arm64.deb"
    run mkdir -p "$BUILD_DIR/venus"
    if [ ! -f "$DEB" ]; then
        run curl -fL --retry 3 --connect-timeout 15 -o "$DEB" "$URL" || \
            die "下载失败：$URL（网络？可改用 --from-source，或手动下载 .deb 后 dpkg -i）"
    fi
    if [ "$DO_DEPS" = 1 ]; then
        run apt-get install -y "$DEB"
    else
        run dpkg -i "$DEB" || warn "dpkg -i 失败（依赖缺失？去掉 --no-deps 再试）"
    fi
fi

step "2) 验证"
if ! have vainfo; then
    if [ "$DO_DEPS" = 1 ]; then
        run apt-get install -y vainfo
    else
        warn "未安装 vainfo（sudo apt install vainfo）"
    fi
fi
if have vainfo; then
    OUT=$(vainfo 2>&1 || true)
    printf '%s\n' "$OUT" | head -15
    case "$OUT" in
        *"Qualcomm Venus"*) log "OK：Qualcomm Venus VA-API 驱动已生效" ;;
        *) warn "vainfo 未显示 Qualcomm Venus；检查 /usr/lib/aarch64-linux-gnu/dri/msm_drv_video.so" ;;
    esac
fi

cat <<'EOF'

提示：
- Firefox：about:config 设 media.ffmpeg.vaapi.enabled=true（repo 的 firefox-user.js 即此）。
- FFmpeg：用 VA-API（-hwaccel vaapi / -c:v h264_vaapi / hevc_vaapi）；本机 v4l2m2m 与 Venus 不兼容。
- GStreamer：v4l2h264dec / v4l2h265dec。
- 源码/发布：https://github.com/scx110a/qcom-va-driver-venus（MIT）
EOF
