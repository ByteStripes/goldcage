#!/bin/bash
# 双击运行隐私自检，并显示真机信息方便对比
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh
instance_pick "${1:-}"
instance_use "$PICKED" || fail "没有这个实例：$PICKED"
echo "############ 实例 $INSTANCE 的容器内看到的信息 ############"
dc exec -u root desktop /usr/local/bin/box-check
echo
echo "############ 真机信息（仅显示在你屏幕上，用于对比） ############"
system_profiler SPHardwareDataType | grep -E "Model Name|Serial Number|Hardware UUID"
networksetup -listallhardwareports | grep -A2 -E "Wi-Fi|Ethernet" | grep -E "Hardware Port|Ethernet Address"
show_notice
echo "按回车关闭"; read -r
