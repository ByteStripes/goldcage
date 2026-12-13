#!/bin/bash
# 双击停止 ClaudeBox（登录状态和设置会保留）。有多套实例时可以选一套或全部。
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh
ALLOW_ALL=1 instance_pick "${1:-}"
if [ "$PICKED" = all ]; then set -- $(instance_list); else set -- "$PICKED"; fi
for i in "$@"; do
  instance_use "$i" || continue
  dc stop && echo "实例 $i 已停止。"
done
