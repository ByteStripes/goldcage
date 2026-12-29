#!/bin/sh
# GoldCage 网关容器入口：内核级硬件断流开关（Hardware Kill-Switch）+ 启动期断网防漏自检
#
# 原理：
# 1. sing-box 所有加密隧道出站包统一打上内核标记 0x29a（default_mark: 666）；
# 2. 在启动 sing-box 之前，先在共享网络命名空间（net + desktop 共用）挂载 nftables 内核防火墙：
#    - 放行 lo 与 tun0 网卡（容器内所有流量必须进入 tun0 走全局代理隧道）；
#    - 在物理出口 eth0 上，仅放行带 0x29a 标记的 sing-box 加密隧道包，以及宿主机内网互通网段
#      （127.0.0.0/8、172.16.0.0/12、192.168.65.0/24 与 host.docker.internal）；
#    - 其余任何试图经 eth0 直接发往公网的 IPv4 / IPv6 / DNS 数据包在内核层一律直接拒绝（Reject）！
# 3. 因此哪怕远端 VPN 节点断线，甚至 sing-box 进程自身崩溃重启导致 tun0 消失，
#    desktop 容器（无 NET_ADMIN 权限，root 也无法卸载防火墙）也只会原地断网，绝无任何直连泄露风险。
set -eu

HOST_INTERNAL_IP="$(awk '$2 == "host.docker.internal" { print $1; exit }' /etc/hosts 2>/dev/null || true)"
EXTRA_V4=""
case "$HOST_INTERNAL_IP" in
  ''|*[!0-9.]*) ;;
  *) EXTRA_V4="ip daddr $HOST_INTERNAL_IP accept" ;;
esac

if command -v nft >/dev/null 2>&1; then
  nft delete table inet goldcage_killswitch 2>/dev/null || true
  nft -f - <<EOF
table inet goldcage_killswitch {
  chain output {
    type filter hook output priority 0; policy accept;
    oifname != "eth0" accept
    meta mark 0x0000029a accept
    ip daddr { 127.0.0.0/8, 172.16.0.0/12, 192.168.65.0/24 } accept
    ${EXTRA_V4}
    reject with icmpx type admin-prohibited
  }
}
EOF

  # 启动期真断网防漏自检：此时 sing-box 尚未启动、tun0 尚不存在（完全等价于 sing-box 崩溃后的极端裸网状态），
  # 验证不带 0x29a 标记直连公网 IP（1.1.1.1:80）必须被内核立即拦截拒绝；若未被拦截则拒绝启动并报错！
  if nc -z -w 1 1.1.1.1 80 >/dev/null 2>&1; then
    echo "[GoldCage Kill-Switch] 严重错误：直连防漏自检未通过（公网裸连未被阻断），已紧急中止启动！" >&2
    exit 1
  fi
else
  echo 'This gateway image needs nftables. No gateway was started.' >&2
  exit 1
fi

exec sing-box "$@"
