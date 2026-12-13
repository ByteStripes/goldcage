#!/bin/bash
# 双击修改用户数据目录，改完会自动重启 ClaudeBox
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-dirs.sh
source mac/lib-dirs.sh
setup_dirs --force
echo
echo "提示：数据目录改了以后，之前的登录状态不会自动搬过去，需要重新登录（或者自己把旧目录里的文件拷过去）。"
read -r -p "现在重启 ClaudeBox 让新目录生效？(Y/n) " yn
if [[ "$yn" != [nN]* ]]; then
  docker compose down >/dev/null 2>&1
  exec "$(dirname "$0")/start.command"
fi
