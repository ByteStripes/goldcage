#!/bin/bash
# 双击修改用户数据目录，改完会自动重启这套 ClaudeBox
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh
instance_pick "${1:-}"
instance_use "$PICKED" || fail "没有这个实例：$PICKED"
setup_dirs --force
echo
echo "提示：数据目录改了以后，之前的登录状态不会自动搬过去，需要重新登录（或者自己把旧目录里的文件拷过去）。"
read -r -p "现在重启实例 $INSTANCE 让新目录生效？(Y/n) " yn
if [[ "$yn" != [nN]* ]]; then
  dc down >/dev/null 2>&1
  exec "$(dirname "$0")/start.command" "$INSTANCE"
fi
