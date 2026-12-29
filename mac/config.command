#!/bin/bash
# 双击修改网络出口（更换 VPN 节点/订阅链接，或切回本机代理端口）及目录/宿主机互通配置
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh

ensure_docker
instance_pick "${1:-}"
instance_use "$PICKED" || fail "没有这个实例：$PICKED"

sb="$(instance_singbox_path)"
cur_mode="$(get_env PROXY_MODE)"; cur_mode="${cur_mode:-port}"
cur_port="$(get_env PROXY_PORT)"
cur_node="$(get_env PROXY_NODE_URL)"

echo
echo "======== 修改实例 ${INSTANCE} 的配置 ========"
echo "  当前网络出口模式：${cur_mode}$( [ "$cur_mode" = "node" ] && [ -n "$cur_node" ] && printf '（独立节点/订阅直连）' || printf '%s' "${cur_port:+（端口 $cur_port）}" )"
echo
echo "  [1] 修改网络出口（更换 VPN 节点/订阅链接，或切回本机代理端口模式）"
echo "  [2] 修改数据目录与宿主机互通（共享目录 / hostrun）"
echo "  [3] 两项都修改"
read -r -p "  请选择 (1/2/3，直接回车默认 1)：" choice
choice="${choice:-1}"

case "$choice" in
  1)
    configure_outlet_interactive "$sb"
    if [ -n "$(dc ps -q net 2>/dev/null)" ]; then
      echo
      echo "正在热切换实例 ${INSTANCE} 的透明网关并做断流防漏校验..."
      dc up -d --force-recreate net || fail "网关重启失败"
      verify_net_killswitch
      check_and_lock_region_ip
      echo "✓ 网络出口已切换生效（桌面容器内已打开的页面无需重启即可走新出口）。"
    else
      read -r -p "现在启动实例 ${INSTANCE} 吗？(Y/n) " yn
      if [[ "$yn" != [nN]* ]]; then
        exec "$(dirname "$0")/start.command" "$INSTANCE"
      fi
    fi
    ;;
  2)
    setup_dirs --force
    echo
    echo "提示：如果改动了「用户数据目录（DATA_DIR）」，之前的登录状态不会自动搬过去；仅修改共享目录不影响登录状态。"
    read -r -p "现在重启实例 ${INSTANCE} 让目录配置生效？(Y/n) " yn
    if [[ "$yn" != [nN]* ]]; then
      dc down >/dev/null 2>&1
      exec "$(dirname "$0")/start.command" "$INSTANCE"
    fi
    ;;
  3)
    configure_outlet_interactive "$sb"
    setup_dirs --force
    echo
    read -r -p "现在重启实例 ${INSTANCE} 让全部新配置生效？(Y/n) " yn
    if [[ "$yn" != [nN]* ]]; then
      dc down >/dev/null 2>&1
      exec "$(dirname "$0")/start.command" "$INSTANCE"
    fi
    ;;
  *)
    fail "无效选项：$choice"
    ;;
esac
[ -t 0 ] && { echo "按回车关闭"; read -r; }
