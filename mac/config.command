#!/bin/bash
# 双击修改用户数据目录与宿主机互通（共享目录 / hostrun），改完会自动重启这套 GoldCage
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh
instance_pick "${1:-}"
instance_use "$PICKED" || fail "没有这个实例：$PICKED"
setup_dirs --force
echo
echo "提示：如果改动了「用户数据目录（DATA_DIR）」，之前的登录状态不会自动搬过去；仅修改共享目录不影响登录状态。"
read -r -p "现在重启实例 ${INSTANCE} 让新配置生效？(Y/n) " yn
if [[ "$yn" != [nN]* ]]; then
  dc down >/dev/null 2>&1
  exec "$(dirname "$0")/start.command" "$INSTANCE"
fi
