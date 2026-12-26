#!/bin/bash
# 双击一键打通或刷新宿主机 SSH 互通（hostrun）：
# - 自动授权容器 SSH 公钥到本机 ~/.ssh/authorized_keys
# - 刷新本机 PATH 与环境变量快照（本机新装了 brew / node 工具或改了 ~/.zshrc 后运行一次即可）
# - 同步宿主机 skill 库（~/.agents/skills）与转发命令清单，并执行端到端自检
# 用法：双击运行，或在终端指定：mac/hostrun.command [实例名] [--keychain on|off]
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh

NAME=""
KC=""
while [ $# -gt 0 ]; do
  case "$1" in
    --keychain) KC="${2:-}"; shift 2 ;;
    *) NAME="$1"; shift ;;
  esac
done

ensure_docker
instance_pick "${NAME}"
instance_use "${PICKED}" || fail "没有这个实例：${PICKED}"

# 如果之前关闭了互通或还未配置共享目录，先引导开启并重启容器挂上目录
if [ "$(get_env HOSTRUN_ENABLED)" = "0" ] || [ -z "$(get_env SKILLS_DIR)$(get_env CODE_DIR)" ]; then
  setup_hostrun_dirs --force
  if [ "$(get_env HOSTRUN_ENABLED)" != "0" ]; then
    echo "正在重新挂载共享目录并启动容器..."
    dc up -d || fail "容器重启失败"
  else
    echo "当前为纯隔离模式，未开启宿主机互通。"
    [ -t 0 ] && { echo "按回车关闭"; read -r; }
    exit 0
  fi
elif [ -z "$(dc ps -q desktop 2>/dev/null)" ]; then
  echo "实例 ${INSTANCE} 当前未运行，正在启动..."
  NO_BROWSER=1 start_instance "${INSTANCE}"
  show_notice
  [ -t 0 ] && { echo "按回车关闭"; read -r; }
  exit 0
fi

ensure_hostrun --force ${KC:+--keychain "$KC"}
show_notice
[ -t 0 ] && { echo "按回车关闭"; read -r; }
