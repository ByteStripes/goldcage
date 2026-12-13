#!/bin/bash
# 隔离的输入测试台：在 GoldCage 桌面容器里另起一块虚拟屏 :99、一个只监听 127.0.0.1:3099 的
# Selkies、一个临时配置的测试 Chrome（DevTools 端口 9399，打开 page.html 的文本框）。
# 不碰正在使用的桌面 :1 和端口 3000。
#
#   lab.sh start           启动；测试 Chrome 使用 keysync 输入法模块（修复后的状态）
#   KEYSYNC=0 lab.sh start 启动；测试 Chrome 不用 keysync（修复前的状态，用来复现丢字）
#   RESERVE=0 lab.sh start 启动；不预占键码（默认预占 RESERVE_KEYCODES，和桌面的 30-user-setup 一致）
#   RESERVE_KEYCODES="8 93 97" lab.sh start   指定预占哪些键码
#   KEYSYNC_SO=/path/im-keysync.so lab.sh start   用指定的模块文件（测试改动过的模块，不用重建镜像）
#   KEYSYNC_LOG=/path/log lab.sh start              模块把看到的每个按键写进日志
#   lab.sh chrome-pid      打印测试 Chrome 主进程 PID（给 stall.sh 用）
#   lab.sh stop            停掉并删除测试目录
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LAB="${LAB_DIR:-/tmp/input-lab}"
SELKIES=/opt/selkies/bin/selkies
XVFB=/opt/selkies/libexec/selkies/Xvfb
CHROME=/opt/google/chrome/chrome

chrome_pid() {
  pgrep -f -- "--user-data-dir=$LAB/chrome" | while read -r p; do
    grep -q -- '--type=' "/proc/$p/cmdline" 2>/dev/null || echo "$p"
  done | head -n1
}

stop() {
  [ -f "$LAB/guard.pid" ] && kill "$(cat "$LAB/guard.pid")" 2>/dev/null
  pkill -f -- "--user-data-dir=$LAB/chrome" 2>/dev/null
  pkill -f -- "$SELKIES --addr=127.0.0.1 --port=3099" 2>/dev/null
  sleep 1
  pkill -f -- "$XVFB :99" 2>/dev/null
  rm -rf "$LAB"
  echo "测试台已停止"
}

start() {
  stop >/dev/null
  mkdir -p "$LAB/xdg" "$LAB/chrome"; chmod 700 "$LAB/xdg"
  env -i HOME="$LAB" PATH=/usr/bin:/bin "$XVFB" :99 -screen 0 1600x1000x24 -nolisten tcp -noreset \
    >"$LAB/xvfb.log" 2>&1 &
  sleep 2
  # 和真实桌面一样预占这 4 个键码（见 desktop/root/custom-cont-init.d/30-user-setup），要在 Selkies 启动前做
  if [ "${RESERVE:-1}" = 1 ]; then
    for kc in ${RESERVE_KEYCODES:-8 93 197 202}; do
      DISPLAY=:99 xmodmap -e "keycode $kc = VoidSymbol"
    done
  fi
  env -i HOME="$LAB" PATH=/opt/selkies/bin:/usr/bin:/bin DISPLAY=:99 XDG_RUNTIME_DIR="$LAB/xdg" LANG=en_US.UTF-8 \
    "$SELKIES" --addr=127.0.0.1 --port=3099 --enable-basic-auth=false --audio-enabled=false \
    --microphone-enabled=false --gamepad-enabled=false --webcam-enabled=false --printing-enabled=false \
    --enable-clipboard=false --encoder=jpeg >"$LAB/selkies.log" 2>&1 &
  local im=()
  if [ "${KEYSYNC:-1}" = 1 ]; then
    im=(GTK_IM_MODULE=keysync)
    if [ -n "${KEYSYNC_SO:-}" ]; then
      "$(ls /usr/lib/*/libgtk-3-0*/gtk-query-immodules-3.0 | head -n1)" "$KEYSYNC_SO" >"$LAB/immodules.cache"
      im+=(GTK_IM_MODULE_FILE="$LAB/immodules.cache")
    fi
    [ -n "${KEYSYNC_LOG:-}" ] && im+=(KEYSYNC_LOG="$KEYSYNC_LOG")
  fi
  env -i HOME="$LAB" PATH=/usr/bin:/bin DISPLAY=:99 LANG=en_US.UTF-8 "${im[@]}" \
    "$CHROME" --user-data-dir="$LAB/chrome" --no-sandbox --no-first-run --no-default-browser-check \
    --password-store=basic --remote-debugging-port=9399 --window-position=0,0 --window-size=1500,900 \
    --app="file://$HERE/page.html" >"$LAB/chrome.log" 2>&1 &
  sleep 6
  # Chrome 托管策略会自动装 Claude 插件并弹出登录页：关掉测试页以外的标签，只留测试页
  # Chrome 托管策略装的 Claude 插件会反复弹出登录页、抢走焦点：测试台运行期间在后台一直守着，
  # 关掉多余页面并把测试页保持在前台（lab.sh stop 时结束）
  cat > "$LAB/guard.py" <<'GUARD'
import json, time, urllib.request
base = "http://127.0.0.1:9399/json"
while True:
    try:
        pages = [t for t in json.load(urllib.request.urlopen(base, timeout=2)) if t["type"] == "page"]
        extra = [t for t in pages if "page.html" not in t["url"]]
        for t in extra:
            urllib.request.urlopen(base + "/close/" + t["id"], timeout=2).read()
        if extra:
            for t in pages:
                if "page.html" in t["url"]:
                    urllib.request.urlopen(base + "/activate/" + t["id"], timeout=2).read()
    except Exception:
        pass
    time.sleep(0.5)
GUARD
  nohup python3 "$LAB/guard.py" >"$LAB/guard.log" 2>&1 &
  echo $! > "$LAB/guard.pid"
  sleep 3
  local pid; pid="$(chrome_pid)"
  # GTK 在第一次需要输入法时才加载模块，刚启动时查进程内存不准，所以只报告设置
  if [ "${KEYSYNC:-1}" = 1 ]; then ks="已启用（${KEYSYNC_SO:-镜像自带的模块}）"; else ks="未启用"; fi
  echo "测试台已启动：Selkies 127.0.0.1:3099，测试 Chrome PID $pid，keysync $ks，预占键码 $([ "${RESERVE:-1}" = 1 ] && echo "${RESERVE_KEYCODES:-8 93 197 202}" || echo 无)"
}

case "${1:-}" in
  start) start ;;
  stop) stop ;;
  chrome-pid) chrome_pid ;;
  *) sed -n '2,10p' "$0"; exit 1 ;;
esac
