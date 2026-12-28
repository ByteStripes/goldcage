#!/bin/bash
# 双击启动 GoldCage 可视化启动器（多环境隔离管理面板），并在本机 /Applications 安装原生 GoldCage.app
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

open_or_reload_launcher_window() {
  local url="$1" reloaded=""
  if [ -d "/Applications/Google Chrome.app" ]; then
    # 若屏幕上已有打开的启动器窗口，直接刷新并前置该窗口（避免停留在旧缓存页面）；否则新开独立 App 窗口
    reloaded="$(osascript -e '
      tell application "Google Chrome"
        repeat with w in windows
          repeat with t in tabs of w
            if URL of t starts with "'"$url"'" then
              reload t
              set index of w to 1
              activate
              return "RELOADED"
            end if
          end repeat
        end repeat
      end tell
      return ""
    ' 2>/dev/null || true)"
    if [ "$reloaded" != "RELOADED" ]; then
      open -na "Google Chrome" --args "--app=${url}" "--window-size=1160,800"
    fi
  elif [ -d "/Applications/Microsoft Edge.app" ]; then
    open -na "Microsoft Edge" --args "--app=${url}" "--window-size=1160,800"
  elif [ -d "/Applications/Chromium.app" ]; then
    open -na "Chromium" --args "--app=${url}" "--window-size=1160,800"
  else
    open "${url}"
  fi
}

start_or_reuse_launcher
install_goldcage_app

if [ "${NO_BROWSER:-0}" != "1" ]; then
  open_or_reload_launcher_window "${LAUNCHER_URL}"
fi

echo "✓ GoldCage 启动器已就绪：${LAUNCHER_URL}"
echo "✓ 本机应用已安装：/Applications/GoldCage.app（启动台 / 聚焦搜索 / 程序坞点击即可独立窗口打开操作 Claude）"
