#!/bin/bash
# venus/uninstall.sh — 卸载 qcom-va-driver（dpkg 安装的包）
set -euo pipefail
exec "$(dirname "$0")/install.sh" --uninstall "$@"
