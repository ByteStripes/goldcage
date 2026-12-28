#!/bin/bash
# 双击启动 GoldCage（Mac）。有多套实例时会让你选择启动哪一套，或全部启动。
# 命令行与 AI 自动部署用法：
#   mac/start.command [实例名]                               启动指定实例（NO_BROWSER=1 时不自动打开浏览器）
#   mac/start.command --auto [--proxy 端口或IP:端口]         非交互全自动部署（默认走本机代理端口，未指定时自动扫描）
#   mac/start.command --auto --node "节点或订阅链接" [--sub-node 序号或关键字]  非交互导入独立 VPN 节点直连部署（零本机 VPN 依赖）
#   mac/start.command --auto --pure-isolation                非交互纯隔离模式部署（不挂载宿主机目录、不开启 SSH 互通）
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh

AUTO_DEPLOY=0
AUTO_PROXY=""
AUTO_NODE=""
AUTO_SUB_NODE=""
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
      [ $# -ge 2 ] || fail "--proxy 需要指定端口（如 7890）、IP:端口或节点链接"
      if printf '%s' "$2" | grep -qE '^(vless|vmess|trojan|ss|hysteria2|hy2|tuic|https?)://'; then
        AUTO_NODE="$2"; export AUTO_NODE
      else
        AUTO_PROXY="$2"; export AUTO_PROXY
      fi
      shift 2 ;;
    --node)
      [ $# -ge 2 ] || fail "--node 需要指定 VPN 节点分享链接或 https:// 订阅链接"
      AUTO_NODE="$2"
      export AUTO_NODE
      shift 2 ;;
    --sub-node)
      [ $# -ge 2 ] || fail "--sub-node 需要指定订阅内的节点序号（如 1）或名称关键字"
      AUTO_SUB_NODE="$2"
      export AUTO_SUB_NODE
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
if [ "${NO_BROWSER:-0}" != 1 ]; then
  ensure_desktop_app
  install_goldcage_app
fi
show_notice
[ "$AUTO_DEPLOY" = 1 ] || echo "提示：如需将 Cmd+W / Cmd+T 优先传进桌面，请点左侧菜单进入全屏（Ctrl+Shift+F），或在窗口模式下直接用 Ctrl+W。"
