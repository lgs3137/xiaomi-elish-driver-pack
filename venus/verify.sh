#!/bin/bash
# venus/verify.sh — 只读自检：Venus VA-API 驱动是否可用
set -euo pipefail
TAG=venus
. "$(dirname "$0")/../install/lib/common.sh"

FAIL=0
ok() { printf '  OK    %s\n' "$*"; }

step "1) Venus 设备节点"
if ls /dev/video-dec* /dev/video-enc* >/dev/null 2>&1; then
    ok "节点：$(ls /dev/video-dec* /dev/video-enc* 2>/dev/null | tr '\n' ' ')"
else
    warn "未找到 /dev/video-dec* /dev/video-enc*"; FAIL=1
fi

step "2) vainfo"
if have vainfo; then
    OUT=$(vainfo 2>&1 || true)
    printf '%s\n' "$OUT" | head -12
    if grep -q 'Qualcomm Venus' <<< "$OUT"; then
        ok "Qualcomm Venus VA-API"
    else
        warn "vainfo 未显示 Qualcomm Venus"; FAIL=1
    fi
    if grep -q 'VAProfileH264High.*VAEntrypointVLD' <<< "$OUT"; then ok "H.264 解码"; else warn "H.264 解码未列出"; fi
    if grep -q 'VAProfileHEVCMain.*VAEntrypointVLD' <<< "$OUT"; then ok "HEVC 解码"; else warn "HEVC 解码未列出"; fi
else
    warn "vainfo 未安装（sudo apt install vainfo）"; FAIL=1
fi

step "3) 安装状态"
if dpkg -s qcom-va-driver >/dev/null 2>&1; then
    ok "dpkg qcom-va-driver $(dpkg-query -W -f='${Version}' qcom-va-driver 2>/dev/null)"
else
    warn "dpkg 未安装 qcom-va-driver（可能是源码/手动安装）"
fi
if [ -f /usr/lib/aarch64-linux-gnu/dri/msm_drv_video.so ]; then
    ok "msm_drv_video.so 存在"
else
    warn "msm_drv_video.so 不存在"; FAIL=1
fi

echo
if [ "$FAIL" = 0 ]; then
    log "venus 自检通过"
else
    warn "venus 自检有 WARN（见上）"
fi
exit "$FAIL"
