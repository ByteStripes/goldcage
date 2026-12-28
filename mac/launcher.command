#!/bin/bash
# 双击启动 GoldCage 可视化启动器（多环境隔离管理面板），并在本机 /Applications 与桌面安装原生 GoldCage.app
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh

start_or_reuse_launcher() {
  local state_file="$PWD/.launcher-state" pid="" port="" _
  if [ -f "$state_file" ]; then
    IFS=: read -r pid port <"$state_file"
    if [ -n "$pid" ] && [ -n "$port" ] && kill -0 "$pid" 2>/dev/null \
       && curl -fsSL -m 1 "http://127.0.0.1:${port}/api/ping" >/dev/null 2>&1; then
      LAUNCHER_URL="http://127.0.0.1:${port}"
      return 0
    fi
    rm -f "$state_file"
  fi

  nohup /usr/bin/perl "$PWD/launcher/server.pl" >/tmp/goldcage-launcher.log 2>&1 &
  for _ in $(seq 1 30); do
    if [ -f "$state_file" ]; then
      IFS=: read -r pid port <"$state_file"
      if [ -n "$port" ] && curl -fsSL -m 1 "http://127.0.0.1:${port}/api/ping" >/dev/null 2>&1; then
        LAUNCHER_URL="http://127.0.0.1:${port}"
        return 0
      fi
    fi
    sleep 0.15
  done
  fail "启动器本地服务未能就绪，请查看 /tmp/goldcage-launcher.log"
}

start_or_reuse_launcher
install_goldcage_app

if [ "${NO_BROWSER:-0}" != "1" ]; then
  if [ -d "/Applications/Google Chrome.app" ]; then
    open -na "Google Chrome" --args "--app=${LAUNCHER_URL}" "--window-size=1160,800"
  elif [ -d "/Applications/Microsoft Edge.app" ]; then
    open -na "Microsoft Edge" --args "--app=${LAUNCHER_URL}" "--window-size=1160,800"
  elif [ -d "/Applications/Chromium.app" ]; then
    open -na "Chromium" --args "--app=${LAUNCHER_URL}" "--window-size=1160,800"
  else
    open "${LAUNCHER_URL}"
  fi
fi

echo "✓ GoldCage 启动器已就绪：${LAUNCHER_URL}"
echo "✓ 本机应用已安装：/Applications/GoldCage.app（启动台 / 聚焦搜索 / 桌面双击即可独立窗口打开操作 Claude）"
