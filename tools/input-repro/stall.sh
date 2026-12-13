#!/bin/bash
# 模拟"应用主线程卡顿"：反复冻结测试 Chrome 的主进程。
#   stall.sh STOP_SECONDS RUN_SECONDS    例如 stall.sh 0.04 0.06 = 每 100ms 冻结 40ms
# Ctrl+C 或 kill 结束；结束时会把进程恢复运行。
PID="$("$(dirname "$0")/lab.sh" chrome-pid)"
[ -n "$PID" ] || { echo "测试 Chrome 没有在运行，先执行 lab.sh start" >&2; exit 1; }
trap 'kill -CONT "$PID" 2>/dev/null; exit 0' INT TERM EXIT
while true; do
  kill -STOP "$PID"; sleep "$1"
  kill -CONT "$PID"; sleep "$2"
done
