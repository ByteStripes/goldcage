#!/bin/bash
# 双击启动 GoldCage（Mac）。有多套实例时会让你选择启动哪一套，或全部启动。
# 也可以在终端里指定：mac/start.command work      （NO_BROWSER=1 时不自动打开浏览器）
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh

first_run_default
ensure_docker
ALLOW_ALL=1 instance_pick "${1:-}"
if [ "$PICKED" = all ]; then
  for i in $(instance_list); do start_instance "$i"; done
else
  start_instance "$PICKED"
fi
[ "${NO_BROWSER:-0}" = 1 ] || ensure_desktop_app
show_notice
echo "提示：如需将 Cmd+W / Cmd+T 优先传进桌面，请点左侧菜单进入全屏（Ctrl+Shift+F），或在窗口模式下直接用 Ctrl+W。"
