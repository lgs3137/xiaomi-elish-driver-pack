#!/bin/bash
# wcd938x-apply.sh — 把 WCD938x 采集节点注入 pack 里的联合 DTB（幂等，带一次备份）
#
# 用法：
#   ./wcd938x-apply.sh                       # 改 ../sm8250-xiaomi-elish-csot.dtb
#   ./wcd938x-apply.sh /path/to/other.dtb    # 改指定 DTB
#
# 备注：脚本只动 DTB 结构，不含任何设备私有二进制；备份为 <dtb>.pre-wcd938x（仅首次）。
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
DTB=${1:-$HERE/../sm8250-xiaomi-elish-csot.dtb}
[ -f "$DTB" ] || { echo "找不到 DTB: $DTB" >&2; exit 1; }
[ -f "$DTB.pre-wcd938x" ] || cp -p "$DTB" "$DTB.pre-wcd938x"
python3 "$HERE/wcd938x-build-dtb.py" "$DTB" "$DTB.tmp"
mv "$DTB.tmp" "$DTB"
echo "OK: 已注入 WCD938x 采集节点 -> $DTB"
echo "校验：python3 $HERE/wcd938x-build-dtb.py --check $DTB"
