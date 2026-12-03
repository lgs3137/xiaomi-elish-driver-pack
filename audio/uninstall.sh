#!/bin/bash
# audio/uninstall.sh — 卸载麦克风采集组件（保留 DTB/内核不动）
set -euo pipefail
TAG=audio
. "$(dirname "$0")/../install/lib/common.sh"
DRY_RUN=${DRY_RUN:-0}
ASSUME_YES=${ASSUME_YES:-0}
export DRY_RUN ASSUME_YES
need_root

step "1) 停用并删除开机服务"
if [ "$DRY_RUN" = 1 ]; then
    echo "    DRY: systemctl disable --now elish-mic-path.service elish-sound-recover.service"
    echo "    DRY: rm -f /etc/systemd/system/elish-mic-path.service /etc/systemd/system/elish-sound-recover.service"
else
    systemctl disable --now elish-mic-path.service 2>/dev/null || true
    systemctl disable --now elish-sound-recover.service 2>/dev/null || true
    rm -f /etc/systemd/system/elish-mic-path.service /etc/systemd/system/elish-sound-recover.service
    systemctl daemon-reload
fi

step "2) 删除命令"
run rm -f /usr/local/bin/elish-mic-setup /usr/local/bin/elish-mic-off /usr/local/bin/elish-mic-record
run rm -f /usr/local/sbin/elish-sound-recover

step "3) 恢复 /etc/asound.conf"
if [ -f /etc/asound.conf.bak-elish ]; then
    run mv -f /etc/asound.conf.bak-elish /etc/asound.conf
    log "已恢复安装前的 /etc/asound.conf"
else
    log "没有备份（安装前不存在 /etc/asound.conf）：保持当前内容，如不需要可手动删除"
fi

step "完成"
log "已卸载；DTB 中的 WCD938x 节点保持不变"
