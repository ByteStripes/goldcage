#!/bin/bash
# 双击启动 GoldCage（Mac）。有多套实例时会让你选择启动哪一套，或全部启动。
# 命令行与 AI 自动部署用法：
#   mac/start.command [实例名]                         启动指定实例（NO_BROWSER=1 时不自动打开浏览器）
#   mac/start.command --auto [--proxy 端口或IP:端口]   非交互全自动部署/启动（自动探测本机代理端口、对齐地区时区、挂载目录并打通 hostrun）
#   mac/start.command --auto --pure-isolation          非交互纯隔离模式部署（不挂载宿主机目录、不开启 SSH 互通）
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh

AUTO_DEPLOY=0
AUTO_PROXY=""
AUTO_ISOLATION=0
TARGET_INSTANCE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --auto)
      AUTO_DEPLOY=1
      export AUTO_DEPLOY
      export NO_BROWSER="${NO_BROWSER:-1}"
      shift ;;
    --proxy)
      [ $# -ge 2 ] || fail "--proxy 需要指定端口或 IP:端口"
      AUTO_PROXY="$2"
      export AUTO_PROXY
      shift 2 ;;
    --pure-isolation)
      AUTO_ISOLATION=1
      export AUTO_ISOLATION
      shift ;;
    --open-browser)
      export NO_BROWSER=0
      shift ;;
    *)
      TARGET_INSTANCE="$1"
      shift ;;
  esac
done

ensure_docker
first_run_default
if [ "$AUTO_DEPLOY" = 1 ]; then
  PICKED="${TARGET_INSTANCE:-default}"
else
  ALLOW_ALL=1 instance_pick "$TARGET_INSTANCE"
fi
if [ "$PICKED" = all ]; then
  for i in $(instance_list); do start_instance "$i"; done
else
  start_instance "$PICKED"
fi
[ "${NO_BROWSER:-0}" = 1 ] || ensure_desktop_app
show_notice
[ "$AUTO_DEPLOY" = 1 ] || echo "提示：如需将 Cmd+W / Cmd+T 优先传进桌面，请点左侧菜单进入全屏（Ctrl+Shift+F），或在窗口模式下直接用 Ctrl+W。"
