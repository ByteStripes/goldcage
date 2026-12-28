#!/bin/bash
# 多开与每套独立身份（被 mac/*.command 调用：source mac/lib-instance.sh）。兼容 macOS 自带的 bash 3.2。
#
# 实例：
#   default    项目根目录的 .env + proxy/sing-box.json，compose 项目名 goldcage
#   <名字>     instances/<名字>/.env + instances/<名字>/sing-box.json，compose 项目名 goldcage-<名字>
# 每套有自己的端口、数据卷（登录状态彼此独立，可以登录不同账号）、主机名、硬件身份和上游代理配置。
# 配置格式修订：yyzjjeYv1BO0Kta9lWOL4_sL

INSTANCES_DIR="instances"
# shellcheck source=lib-dirs.sh
. mac/lib-dirs.sh   # get_env / set_env / setup_dirs，都作用于 $ENV_FILE

fail() { echo; echo "✗ $*"; [ -t 0 ] && { echo "按回车关闭"; read -r; }; exit 1; }

# ---------- 署名声明 ----------
# GoldCage 由 jidouqie 免费提供（抖音「吉豆茄」）。
# 作者自用：.env 里 LICENSE_KEY 的 SHA-256 等于下面的值时不显示。其他人请保留署名。
NOTICE_OWNER_SHA256=2f1792f6f93acdbae1c68d219296b179a6f3851d2bb3b49c6e14f055606a66d7
# 作者自用：不显示署名声明，也不在桌面放图标
is_author() {
  local k
  k="$(grep -E '^LICENSE_KEY=' .env 2>/dev/null | tail -n1 | cut -d= -f2-)"
  [ -n "$k" ] && [ "$(printf %s "$k" | shasum -a 256 | cut -d' ' -f1)" = "$NOTICE_OWNER_SHA256" ]
}
show_notice() {
  if is_author; then return 0; fi
  echo
  echo "────────────────────────────────────────────────────────────"
  echo " GoldCage 金丝笼 · 免费、源码公开的 Claude 隔离桌面方案"
  echo " 作者 jidouqie · X / Bilibili / 抖音 / YouTube / 公众号 全网同名「吉豆茄」"
  echo " 源码：https://github.com/jidouqie/goldcage"
  echo "────────────────────────────────────────────────────────────"
}

instance_list() {
  echo default
  local d
  for d in "$INSTANCES_DIR"/*/; do [ -f "${d}.env" ] && basename "$d"; done 2>/dev/null
}

# 切换到某个实例：设置 INSTANCE / ENV_FILE / PROJECT
instance_use() {
  INSTANCE="$1"
  if [ "$INSTANCE" = default ]; then ENV_FILE=".env"; PROJECT="goldcage"
  else ENV_FILE="$INSTANCES_DIR/$INSTANCE/.env"; PROJECT="goldcage-$INSTANCE"; fi
  [ -f "$ENV_FILE" ] || { echo "找不到实例 $INSTANCE 的配置：$ENV_FILE"; return 1; }
}

dc() {
  local files=(-f compose.yaml)
  [ -f compose.override.yaml ] && files+=(-f compose.override.yaml)
  [ -f compose.custom.yaml ] && files+=(-f compose.custom.yaml)
  if [ "${INSTANCE:-default}" != default ] && [ -f "$INSTANCES_DIR/$INSTANCE/compose.custom.yaml" ]; then
    files+=(-f "$INSTANCES_DIR/$INSTANCE/compose.custom.yaml")
  fi
  docker compose -p "$PROJECT" --env-file "$ENV_FILE" "${files[@]}" "$@"
}

port_of() { ( instance_use "$1" >/dev/null 2>&1 && p="$(get_env DESKTOP_PORT)" && echo "${p:-3000}" ); }

# 选择实例：参数里给了就用参数；只有一套时直接用；否则列出来让用户选。ALLOW_ALL=1 时多一个"全部"。
# 结果放在 PICKED（实例名或 all）
instance_pick() {
  local arg="${1:-}" names=() n i ans name
  if [ -n "$arg" ]; then PICKED="$arg"; return 0; fi
  for name in $(instance_list); do names+=("$name"); done
  n=${#names[@]}
  if [ "$n" -le 1 ]; then PICKED=default; return 0; fi
  echo
  echo "【选择实例】"
  for ((i = 0; i < n; i++)); do printf '  %d) %-14s http://127.0.0.1:%s\n' $((i + 1)) "${names[$i]}" "$(port_of "${names[$i]}")"; done
  [ "${ALLOW_ALL:-0}" = 1 ] && echo "  a) 全部"
  read -r -p "  请输入编号（直接回车选 1）：" ans
  ans="${ans:-1}"
  if [ "${ALLOW_ALL:-0}" = 1 ] && [[ "$ans" == [aA] ]]; then PICKED=all; return 0; fi
  if [[ "$ans" =~ ^[0-9]+$ ]] && [ "$ans" -ge 1 ] && [ "$ans" -le "$n" ]; then PICKED="${names[$((ans - 1))]}"; return 0; fi
  fail "无效的编号：$ans"
}

# ---------- 身份 ----------

# 像真实 Linux 电脑的主机名：常见英文名 + 常见后缀，例如 maya-desktop。不用 box-3f9a 这种一眼可识别的格式。
gen_hostname() {
  local names=(alex amy andrew anna ben beth brian carlos chris claire daniel david diana emily emma eric ethan
    grace hannah henry isaac jack james jason jen jenny jessica john jordan josh julia kate kevin kyle laura leo
    linda lucas luke maria mark matt maya megan michael mike nate nick nina noah olivia omar paul peter rachel
    ryan sam sara sean sophia steve tom tony tyler victor will zoe aaron adam alan amber angela ashley austin
    blake brandon caleb cameron chloe cody colin dan derek dylan elena eli evan felix frank gavin hailey ian
    ivan jake jared jeff joel kai karen leah lily logan mason max mia nathan owen quinn ray riley rob ruby
    scott seth simon tara theo tim tina wes xavier yuri zack)
  local suf=(desktop desktop desktop pc pc workstation linux debian dev home office tower)
  local n="${names[$((RANDOM % ${#names[@]}))]}"
  if [ $((RANDOM % 10)) -eq 0 ]; then printf '%s\n' "$n"
  else printf '%s-%s\n' "$n" "${suf[$((RANDOM % ${#suf[@]}))]}"; fi
}

# 旧版本 .env.example / compose 的固定默认值：碰到就当成没设置，重新生成
is_old_default_hostname() { case "$1" in ""|debian-desktop) return 0 ;; esac; return 1; }

# 确保当前实例有自己的主机名和数据卷名（只在缺失或还是旧默认值时生成，之后保持不变）
ensure_identity() {
  local h v
  h="$(get_env BOX_HOSTNAME)"
  if is_old_default_hostname "$h"; then
    h="$(gen_hostname)"; set_env BOX_HOSTNAME "$h"
    echo "  已为实例 $INSTANCE 生成主机名：$h"
  fi
  v="$(get_env DATA_VOLUME)"
  if [ -z "$v" ]; then
    if [ "$INSTANCE" = default ] && docker volume inspect claudebox-home >/dev/null 2>&1; then
      v=claudebox-home      # 旧安装：沿用已有数据卷，登录状态不丢
    elif [ "$INSTANCE" = default ]; then
      v=desktop_config
    else
      v="desktop-${INSTANCE}_config"
    fi
    set_env DATA_VOLUME "$v"
  fi
}

# ---------- 新建实例 ----------

port_in_use() {
  local p="$1" i
  for i in $(instance_list); do [ "$(port_of "$i")" = "$p" ] && return 0; done
  lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1
}

free_port() { local p=3100; while port_in_use "$p"; do p=$((p + 1)); done; echo "$p"; }

new_instance() {
  local name="$1" dir base_env base_sb port cur
  [[ "$name" =~ ^[a-z0-9][a-z0-9-]{0,19}$ ]] || fail "实例名只能用小写字母、数字和连字符，最多 20 个字符：$name"
  [ "$name" != default ] || fail "default 是默认实例的名字，请换一个"
  dir="$INSTANCES_DIR/$name"
  [ ! -e "$dir" ] || fail "实例 $name 已经存在：$dir"

  base_env=".env"; [ -f "$base_env" ] || base_env=".env.example"
  base_sb="proxy/sing-box.json"; [ -f "$base_sb" ] || base_sb="proxy/sing-box.json.example"
  mkdir -p "$dir" || fail "无法创建 $dir"
  cp "$base_env" "$dir/.env"
  cp "$base_sb" "$dir/sing-box.json"
  chmod 600 "$dir/.env"

  instance_use "$name" || fail "实例配置创建失败"
  port="$(free_port)"
  set_env DESKTOP_PORT "$port"
  set_env BOX_HOSTNAME "$(gen_hostname)"
  set_env DATA_VOLUME "desktop-${name}_config"
  set_env SINGBOX_CONFIG "./$dir/sing-box.json"
  set_env DATA_DIR ""      # 数据放在这套自己的 Docker 数据卷里
  # 新实例按它自己选用的网络出口（独立 VPN 节点或代理端口）所在具体城市自动匹配城市时区与地区（语言仍保持纯英文）
  set_env BOX_COUNTRY auto
  set_env BOX_CITY ""
  set_env BOX_TZ auto
  set_env BOX_LANG auto
  set_env BOX_LOCKED_IP ""

  local cur_host def
  cur_host="$(sed -nE '/"outbounds"/,/\}/ s/.*"server":[[:space:]]*"([^"]*)".*/\1/p' "$dir/sing-box.json" | head -n1)"
  cur="$(sed -nE 's/.*"server_port":[[:space:]]*([0-9]+).*/\1/p' "$dir/sing-box.json" | head -n1)"
  def="${cur:-7890}"
  if [ -n "$cur_host" ] && [ "$cur_host" != host.docker.internal ]; then def="${cur_host}:${def}"; fi
  echo
  echo "【实例 $name 的网络出口】"
  echo "  提示：多开时建议选 [2] 为每套实例分别导入不同的独立 VPN 节点链接，实现两套环境的出口 IP 100% 物理隔离。"
  configure_outlet_interactive "$dir/sing-box.json" "$def"

  echo
  echo "  已创建实例 ${name}：端口 ${port}，主机名 $(get_env BOX_HOSTNAME)，数据卷 $(get_env DATA_VOLUME)"
  echo "  提示：每多开一套，建议在 Docker Desktop 里多分配 4–6 GB 内存，并按需调低 $dir/.env 里的 MEM_LIMIT。"
}

# ---------- 启动 ----------

ensure_docker() {
  if ! docker info >/dev/null 2>&1; then
    if [ ! -d "/Applications/Docker.app" ] && ! command -v docker >/dev/null 2>&1; then
      fail "未检测到 Docker Desktop，请先安装 Docker Desktop（https://www.docker.com/products/docker-desktop/）后重试"
    fi
    echo "正在启动 Docker Desktop..."
    open -a Docker
    local _
    for _ in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 2; done
  fi
  docker info >/dev/null 2>&1 || fail "Docker 没有启动成功，请手动打开 Docker Desktop 后重试"
  local ncpu mem_bytes mem_gb
  ncpu="$(docker info --format '{{.NCPU}}' 2>/dev/null || echo 0)"
  mem_bytes="$(docker info --format '{{.MemTotal}}' 2>/dev/null || echo 0)"
  if [[ "$ncpu" =~ ^[0-9]+$ ]] && [[ "$mem_bytes" =~ ^[0-9]+$ ]] && [ "$mem_bytes" -gt 0 ]; then
    mem_gb=$(( (mem_bytes + 536870912) / 1073741824 ))
    if [ "$ncpu" -lt 4 ] || [ "$mem_bytes" -lt 5800000000 ]; then
      echo "  ⚠ 检测到 Docker Desktop 当前仅分配 ${ncpu} 核 CPU / 约 ${mem_gb} GB 内存，桌面画面和浏览器容易卡顿；"
      echo "    建议在 Docker Desktop → Settings → Resources 中调至 6 核以上 CPU、8 GB 以上内存。"
    fi
  fi
}

instance_singbox_path() {
  local sb
  sb="$(get_env SINGBOX_CONFIG)"
  printf '%s' "${sb:-./proxy/sing-box.json}"
}

instance_proxy_applied_file() {
  local sb dir
  sb="$(instance_singbox_path)"
  dir="$(dirname "$sb")"
  printf '%s/.proxy-applied' "$dir"
}

current_proxy_env_spec() {
  printf '%s|%s|%s|%s' "$(get_env PROXY_MODE)" "$(get_env PROXY_PORT)" "$(get_env PROXY_NODE_URL)" "$(get_env PROXY_SUB_NODE)"
}

record_proxy_applied() {
  local f
  f="$(instance_proxy_applied_file)"
  mkdir -p "$(dirname "$f")"
  printf '%s\n' "$(current_proxy_env_spec)" > "$f"
}

# ---------- 临时 sing-box 桥接容器（用于在宿主机无任何 VPN 时测试节点、探测 GeoIP 及加速 docker build） ----------
BRIDGE_CONTAINER=""
BRIDGE_JSON=""
BRIDGE_PORT=""

stop_singbox_bridge() {
  if [ -n "${BRIDGE_CONTAINER:-}" ]; then
    docker rm -f "$BRIDGE_CONTAINER" >/dev/null 2>&1 || true
    BRIDGE_CONTAINER=""
  fi
  if [ -n "${BRIDGE_JSON:-}" ]; then
    rm -f "$BRIDGE_JSON" >/dev/null 2>&1 || true
    BRIDGE_JSON=""
  fi
  BRIDGE_PORT=""
}

start_singbox_bridge() {
  local sb="$1" p _
  stop_singbox_bridge
  [ -f "$sb" ] || return 1
  p=18910
  while [ "$p" -lt 18999 ] && nc -z 127.0.0.1 "$p" >/dev/null 2>&1; do p=$((p + 1)); done
  BRIDGE_JSON="$(mktemp "${TMPDIR:-/tmp}/gc-sb-bridge.XXXXXX")"
  perl -MJSON::PP -e '
    open my $fh, "<:raw", $ARGV[0] or die $!;
    local $/; my $cfg = decode_json(<$fh>); close $fh;
    $cfg->{inbounds} = [{ type => "mixed", tag => "mixed-in", listen => "0.0.0.0", listen_port => 1080 }];
    open my $out, ">:raw", $ARGV[1] or die $!;
    print $out encode_json($cfg); close $out;
  ' "$sb" "$BRIDGE_JSON" || { stop_singbox_bridge; return 1; }
  chmod 644 "$BRIDGE_JSON"

  BRIDGE_CONTAINER="goldcage-bridge-$$-$RANDOM"
  BRIDGE_PORT="$p"
  trap 'stop_singbox_bridge' EXIT INT TERM
  if ! docker run -d --rm --name "$BRIDGE_CONTAINER" \
         --add-host "host.docker.internal:host-gateway" \
         -p "127.0.0.1:${BRIDGE_PORT}:1080" \
         -v "${BRIDGE_JSON}:/etc/sing-box/config.json:ro" \
         ghcr.io/sagernet/sing-box:latest run -c /etc/sing-box/config.json >/dev/null 2>&1; then
    stop_singbox_bridge
    return 1
  fi

  for _ in $(seq 1 25); do
    if nc -z -G 1 127.0.0.1 "$BRIDGE_PORT" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.2
  done
  stop_singbox_bridge
  return 1
}

# 下载订阅链接（优先宿主机直连拉取；若被墙阻断且本机恰好开着代理端口则自动回退借道拉取）
fetch_subscription_to_file() {
  local url="$1" dest="$2" ua="sing-box/1.14 ClashMetaForAndroid/2.10" sys_ports p
  if curl -fsSL -m 12 -A "$ua" "$url" -o "$dest" 2>/dev/null && [ -s "$dest" ]; then
    return 0
  fi
  sys_ports="$(scutil --proxy 2>/dev/null | awk '/(SOCKSPort|HTTPPort|HTTPSPort)[[:space:]]*:/ { print $3 }' | tr '\n' ' ')"
  for p in $sys_ports 7890 7897 7891 10808 10809 20170 1080 3066; do
    [[ "$p" =~ ^[0-9]{1,5}$ ]] || continue
    nc -z -G 1 127.0.0.1 "$p" >/dev/null 2>&1 || continue
    if curl -fsSL -m 12 -A "$ua" --socks5-hostname "127.0.0.1:${p}" "$url" -o "$dest" 2>/dev/null && [ -s "$dest" ]; then
      return 0
    fi
  done
  return 1
}

is_subscription_http_url() {
  local u="$1"
  case "$u" in
    http://*|https://*)
      # 带路径/查询参数的 http(s) URL 视为订阅链接；形如 http://user:pass@host:port 无路径的视为 HTTP 代理节点
      local rest="${u#*://}"
      case "$rest" in
        */*|*\?*) return 0 ;;
        *@*) return 1 ;;
        *) return 0 ;;
      esac ;;
    *) return 1 ;;
  esac
}

# 模式 1：询问本机 / 局域网代理端口
ask_proxy_port() {
  local sb="$1" def="${2:-7890}" ans yn host port test_host code
  echo "  · 代理软件装在这台 Mac 上：只填端口，例如 7890（请确保代理软件已开启「全局 Global 模式」）"
  echo "  · 代理在局域网另一台电脑上：填 IP:端口，例如 192.168.1.10:7890（需开启「允许局域网连接」）"
  while true; do
    read -r -p "  请输入代理端口（直接回车用 ${def}）：" ans || fail "没有读到输入，请双击 mac/start.command 运行"
    ans="${ans:-$def}"; ans="${ans// /}"; ans="${ans#*://}"; ans="${ans%/}"
    if [[ "$ans" =~ ^[0-9]{1,5}$ ]]; then
      host=host.docker.internal; port="$ans"
    elif [[ "$ans" =~ ^([A-Za-z0-9.-]+):([0-9]{1,5})$ ]]; then
      host="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[2]}"
    else
      echo "  ✗ 格式不对：只填端口（7890），或者填 IP:端口（192.168.1.10:7890）"; continue
    fi
    if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then echo "  ✗ 端口要在 1 到 65535 之间"; continue; fi
    case "$host" in localhost|127.0.0.1) host=host.docker.internal ;; esac
    test_host="$host"; [ "$host" = host.docker.internal ] && test_host=127.0.0.1
    printf '  正在测试端口连通性...'
    code="$(curl -s -o /dev/null -m 8 -w '%{http_code}' --socks5-hostname "${test_host}:${port}" https://www.gstatic.com/generate_204 2>/dev/null || true)"
    if [ "$code" = 204 ]; then echo " 可以连通 ✓"; break; fi
    echo " 连不通"
    read -r -p "  请确认代理软件开着、端口没填错。直接回车重新填写，输入 y 仍然使用这个地址：" yn || fail "没有读到输入"
    case "$yn" in [yY]*) break ;; esac
  done

  perl proxy/render-singbox.pl --mode port --port "${host}:${port}" --out "$sb" >/dev/null || fail "生成 sing-box 配置失败"
  set_env PROXY_MODE port
  if [ "$host" = host.docker.internal ]; then
    set_env PROXY_PORT "$port"
    PROXY_SHOWN="本机端口 ${port}"
  else
    set_env PROXY_PORT "${host}:${port}"
    PROXY_SHOWN="${host}:${port}"
  fi
  set_env PROXY_NODE_URL ""
  set_env PROXY_SUB_NODE ""
  set_env PROXY_URL "http://${host}:${port}"
}

# 将节点链接或订阅 URL 渲染为 sing-box.json（支持交互选节点与非交互指定 sel）
render_node_url_to_singbox() {
  local url="$1" sel="$2" sb="$3" interactive="${4:-0}" sub_tmp="" list_out count pick summary
  if is_subscription_http_url "$url"; then
    sub_tmp="$(mktemp "${TMPDIR:-/tmp}/gc-sub.XXXXXX")"
    echo "  正在拉取订阅链接..."
    if ! fetch_subscription_to_file "$url" "$sub_tmp"; then
      rm -f "$sub_tmp"
      return 1
    fi
    if ! list_out="$(perl proxy/render-singbox.pl --mode node --sub-file "$sub_tmp" --list 2>/dev/null)"; then
      rm -f "$sub_tmp"
      return 1
    fi
    count="$(printf '%s\n' "$list_out" | awk 'NF>0{c++} END{print c+0}')"
    if [ "$count" -gt 1 ] && [ "$interactive" = "1" ] && [ -z "$sel" ]; then
      echo "  已从订阅解析出 ${count} 个节点："
      printf '%s\n' "$list_out" | awk -F'\t' '{ printf "    [%s] %-10s %-26s %s\n", $1, $2, $3, $4 }'
      read -r -p "  请输入本套环境要绑定的节点序号或关键字（直接回车默认选 1）：" pick
      sel="${pick:-1}"
    fi
    [ -z "$sel" ] && sel="1"
    if ! summary="$(perl proxy/render-singbox.pl --mode node --sub-file "$sub_tmp" --select "$sel" --out "$sb")"; then
      rm -f "$sub_tmp"
      return 1
    fi
    rm -f "$sub_tmp"
  else
    sel=""
    if ! summary="$(perl proxy/render-singbox.pl --mode node --uri "$url" --out "$sb")"; then
      return 1
    fi
  fi
  SELECTED_SUB_NODE="$sel"
  RENDERED_NODE_SUMMARY="$(printf '%s' "$summary" | awk -F'\t' '{ printf "%s (%s · %s)", $3, $1, $2 }')"
  return 0
}

# 模式 2：询问独立 VPN 节点分享链接或订阅链接（容器内置 sing-box 直连，不依赖本机任何 VPN）
ask_proxy_node() {
  local sb="$1" preset="${2:-}" link yn tmp_sb code
  echo "  支持直接粘贴自建 VPN 节点分享链接或订阅链接："
  echo "  · 单节点链接：vless://  hy2://  hysteria2://  trojan://  vmess://  ss://  tuic://  socks5://"
  echo "  · 订阅链接：  https://...（支持 Base64 / Clash YAML / sing-box JSON 订阅；多节点可选择）"
  echo "  （导入后由本容器内置 sing-box 100% 全局直连该节点，对本机 VPN 零依赖、零改动）"
  while true; do
    if [ -n "$preset" ]; then
      link="$preset"; preset=""
    else
      read -r -p "  请粘贴节点链接或订阅链接：" link || fail "没有读到输入，请双击 mac/start.command 运行"
    fi
    link="$(printf '%s' "$link" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    [ -n "$link" ] || { echo "  ✗ 链接不能为空"; continue; }

    tmp_sb="$(mktemp "${TMPDIR:-/tmp}/gc-sb-cand.XXXXXX")"
    SELECTED_SUB_NODE=""
    RENDERED_NODE_SUMMARY=""
    if ! render_node_url_to_singbox "$link" "" "$tmp_sb" 1; then
      rm -f "$tmp_sb"
      echo "  ✗ 无法解析该节点或订阅链接，请检查链接是否完整（支持 vless / hy2 / trojan / vmess / ss / tuic / socks5 或订阅 URL）"
      continue
    fi
    if ! docker run --rm -i ghcr.io/sagernet/sing-box:latest check -c /dev/stdin <"$tmp_sb" >/dev/null 2>&1; then
      rm -f "$tmp_sb"
      echo "  ✗ 生成的节点参数未通过 sing-box 校验，请检查链接参数是否正确"
      continue
    fi

    printf '  正在通过容器独立测试节点 %s 连通性...' "$RENDERED_NODE_SUMMARY"
    code=""
    if start_singbox_bridge "$tmp_sb"; then
      code="$(curl -s -o /dev/null -m 10 -w '%{http_code}' --socks5-hostname "127.0.0.1:${BRIDGE_PORT}" https://www.gstatic.com/generate_204 2>/dev/null || true)"
      stop_singbox_bridge
    fi
    if [ "$code" = 204 ]; then
      echo " 可以连通 ✓（100% 容器内全局隧道）"
      mv "$tmp_sb" "$sb"
      chmod 644 "$sb"
      break
    fi
    echo " 暂未连通"
    read -r -p "  节点连接超时或被阻断。直接回车重新粘贴其他链接，输入 y 仍然保存此节点：" yn || { rm -f "$tmp_sb"; fail "没有读到输入"; }
    case "$yn" in
      [yY]*) mv "$tmp_sb" "$sb"; chmod 644 "$sb"; break ;;
      *) rm -f "$tmp_sb" ;;
    esac
  done

  set_env PROXY_MODE node
  set_env PROXY_NODE_URL "$link"
  set_env PROXY_SUB_NODE "${SELECTED_SUB_NODE:-}"
  set_env PROXY_URL ""
  PROXY_SHOWN="独立节点直连 · ${RENDERED_NODE_SUMMARY}"
}

# 交互式选择网络出口模式（默认 1 本机代理端口；选 2 或直接粘贴链接则走容器独立节点直连）
configure_outlet_interactive() {
  local sb="$1" def_port="${2:-}" mode_ans cur_p
  cur_p="$(get_env PROXY_PORT)"
  [ -z "$def_port" ] && def_port="${cur_p:-7890}"
  echo "  请选择这套环境的网络出口方式（后期随时可双击 mac/config.command 或改 .env 切换）："
  echo "    [1] 使用本机 / 局域网代理软件的全局端口（默认，直接回车）"
  echo "    [2] 导入独立 VPN 节点链接 / 订阅链接（容器直连，不依赖本机 VPN；多开每套可导不同节点实现 IP 完全隔离）"
  while true; do
    read -r -p "  请选择 1 或 2（也可直接粘贴节点/订阅链接）：" mode_ans || fail "没有读到输入，请双击 mac/start.command 运行"
    mode_ans="$(printf '%s' "$mode_ans" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    case "$mode_ans" in
      ""|1)
        ask_proxy_port "$sb" "$def_port"
        break ;;
      2)
        ask_proxy_node "$sb" ""
        break ;;
      vless://*|vmess://*|trojan://*|ss://*|hysteria2://*|hy2://*|tuic://*|socks5://*|socks://*|http://*|https://*)
        ask_proxy_node "$sb" "$mode_ans"
        break ;;
      *)
        if [[ "$mode_ans" =~ ^([A-Za-z0-9.-]+:)?[0-9]{2,5}$ ]]; then
          ask_proxy_port "$sb" "$mode_ans"
          break
        fi
        echo "  ✗ 请输入 1、2，或直接粘贴节点链接 / 端口号" ;;
    esac
  done
  record_proxy_applied
  echo "  ✓ 已配置网络出口：${PROXY_SHOWN}"
}

# 非交互自动配置出口（支持 --node 独立节点/订阅，或 --proxy / 自动扫描本机混合代理端口）
auto_configure_proxy() {
  local sb="$1" cand="" ans host port test_host code p sys_ports tmp_sb
  if [ -n "${AUTO_NODE:-}" ]; then
    tmp_sb="$(mktemp "${TMPDIR:-/tmp}/gc-sb-auto.XXXXXX")"
    SELECTED_SUB_NODE=""
    RENDERED_NODE_SUMMARY=""
    render_node_url_to_singbox "$AUTO_NODE" "${AUTO_SUB_NODE:-}" "$tmp_sb" 0 \
      || { rm -f "$tmp_sb"; fail "无法解析 --node 指定的节点或订阅链接"; }
    docker run --rm -i ghcr.io/sagernet/sing-box:latest check -c /dev/stdin <"$tmp_sb" >/dev/null 2>&1 \
      || { rm -f "$tmp_sb"; fail "节点配置未通过 sing-box 校验"; }
    code=""
    if start_singbox_bridge "$tmp_sb"; then
      code="$(curl -s -o /dev/null -m 10 -w '%{http_code}' --socks5-hostname "127.0.0.1:${BRIDGE_PORT}" https://www.gstatic.com/generate_204 2>/dev/null || true)"
      stop_singbox_bridge
    fi
    [ "$code" = 204 ] || { rm -f "$tmp_sb"; fail "指定的独立 VPN 节点无法连通外网（${RENDERED_NODE_SUMMARY}）"; }
    mv "$tmp_sb" "$sb"
    chmod 644 "$sb"
    set_env PROXY_MODE node
    set_env PROXY_NODE_URL "$AUTO_NODE"
    set_env PROXY_SUB_NODE "${SELECTED_SUB_NODE:-}"
    set_env PROXY_URL ""
    record_proxy_applied
    PROXY_SHOWN="独立节点直连 · ${RENDERED_NODE_SUMMARY}"
    echo "  ✓ 已自动导入并验证独立 VPN 节点：${PROXY_SHOWN}"
    return 0
  fi

  if [ -n "${AUTO_PROXY:-}" ]; then
    ans="${AUTO_PROXY// /}"; ans="${ans#*://}"; ans="${ans%/}"
    if [[ "$ans" =~ ^[0-9]{1,5}$ ]]; then
      host=host.docker.internal; port="$ans"
    elif [[ "$ans" =~ ^([A-Za-z0-9.-]+):([0-9]{1,5})$ ]]; then
      host="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[2]}"
    else
      fail "--proxy 格式无效（应为端口如 7890，或 IP:端口如 192.168.1.10:7890；节点链接请用 --node）：${AUTO_PROXY}"
    fi
    case "$host" in localhost|127.0.0.1) host=host.docker.internal ;; esac
    test_host="$host"; [ "$host" = host.docker.internal ] && test_host=127.0.0.1
    code="$(curl -s -o /dev/null -m 6 -w '%{http_code}' --socks5-hostname "${test_host}:${port}" https://www.gstatic.com/generate_204 2>/dev/null || true)"
    [ "$code" = 204 ] || fail "指定的代理 ${test_host}:${port} 无法连通（需同时支持 SOCKS5 与 HTTP 的混合端口）"
    cand="${host}:${port}"
  else
    sys_ports="$(scutil --proxy 2>/dev/null | awk '/(SOCKSPort|HTTPPort|HTTPSPort)[[:space:]]*:/ { print $3 }' | tr '\n' ' ')"
    for p in $sys_ports 7890 7897 7891 10808 10809 20170 1080 3066 6152 6153; do
      [[ "$p" =~ ^[0-9]{1,5}$ ]] || continue
      [ "$p" -ge 1 ] && [ "$p" -le 65535 ] || continue
      nc -z -G 1 127.0.0.1 "$p" >/dev/null 2>&1 || continue
      code="$(curl -s -o /dev/null -m 5 -w '%{http_code}' --socks5-hostname "127.0.0.1:${p}" https://www.gstatic.com/generate_204 2>/dev/null || true)"
      if [ "$code" = 204 ]; then
        host=host.docker.internal; port="$p"; cand="${host}:${port}"
        break
      fi
    done
    [ -n "$cand" ] || fail "自动探测未找到可用的本机代理端口。请开启代理软件，或传入独立节点链接重跑：./mac/start.command --auto --node \"<节点或订阅链接>\""
  fi

  perl proxy/render-singbox.pl --mode port --port "${host}:${port}" --out "$sb" >/dev/null || fail "生成 sing-box 配置失败"
  set_env PROXY_MODE port
  if [ "$host" = host.docker.internal ]; then
    set_env PROXY_PORT "$port"
    PROXY_SHOWN="本机端口 ${port}"
  else
    set_env PROXY_PORT "${host}:${port}"
    PROXY_SHOWN="${host}:${port}"
  fi
  set_env PROXY_NODE_URL ""
  set_env PROXY_SUB_NODE ""
  set_env PROXY_URL "http://${host}:${port}"
  record_proxy_applied
  echo "  ✓ 已自动探测并配置上游代理：${PROXY_SHOWN}"
}

# 检测用户是否手动编辑了 .env 中的 PROXY_MODE / PROXY_PORT / PROXY_NODE_URL / PROXY_SUB_NODE；若有改动自动重新生成 sing-box.json 并热重启网关
sync_outlet_from_env() {
  local sb mode port_val node_val sub_val applied_file cur_spec old_spec tmp_sb host prt
  sb="$(instance_singbox_path)"
  mode="$(get_env PROXY_MODE)"
  [ -z "$mode" ] && return 0
  if [ "$mode" = "custom" ]; then
    [ -f "$sb" ] || fail "PROXY_MODE=custom 但找不到自定义配置文件：$sb"
    set_env PROXY_URL ""
    return 0
  fi

  applied_file="$(instance_proxy_applied_file)"
  cur_spec="$(current_proxy_env_spec)"
  old_spec="$(cat "$applied_file" 2>/dev/null || true)"
  if [ -f "$sb" ] && [ -f "$applied_file" ] && [ "$cur_spec" = "$old_spec" ]; then
    return 0
  fi
  # 兼容升级前已有 sing-box.json 但尚无 .proxy-applied 的老实例：若用户在 .env 未填节点链接且模式为默认 port，仅补记快照不覆盖
  if [ -f "$sb" ] && [ ! -f "$applied_file" ] && [ "$mode" = "port" ] && [ -z "$(get_env PROXY_NODE_URL)" ]; then
    local exist_port
    exist_port="$(sed -nE '/"outbounds"/,/\}/ s/.*"server_port":[[:space:]]*([0-9]+).*/\1/p' "$sb" | head -n1)"
    port_val="$(get_env PROXY_PORT)"
    if [ -z "$port_val" ] || [ "$port_val" = "$exist_port" ] || [ "$port_val" = "7890" ]; then
      [ -n "$exist_port" ] && set_env PROXY_PORT "$exist_port"
      record_proxy_applied
      return 0
    fi
  fi

  if [ "$mode" = "node" ]; then
    node_val="$(get_env PROXY_NODE_URL)"
    sub_val="$(get_env PROXY_SUB_NODE)"
    [ -n "$node_val" ] || fail ".env 中设置了 PROXY_MODE=node，但 PROXY_NODE_URL 为空；请填入节点/订阅链接或运行 mac/config.command"
    tmp_sb="$(mktemp "${TMPDIR:-/tmp}/gc-sb-sync.XXXXXX")"
    render_node_url_to_singbox "$node_val" "$sub_val" "$tmp_sb" 0 \
      || { rm -f "$tmp_sb"; fail "无法解析 .env 中的 PROXY_NODE_URL，请检查链接格式"; }
    docker run --rm -i ghcr.io/sagernet/sing-box:latest check -c /dev/stdin <"$tmp_sb" >/dev/null 2>&1 \
      || { rm -f "$tmp_sb"; fail ".env 中 PROXY_NODE_URL 生成的配置未通过 sing-box 校验"; }
    mkdir -p "$(dirname "$sb")"
    mv "$tmp_sb" "$sb"
    chmod 644 "$sb"
    set_env PROXY_URL ""
    record_proxy_applied
    echo "  ↻ 已根据 .env 中的 PROXY_NODE_URL 自动更新 sing-box 节点配置：${RENDERED_NODE_SUMMARY}"
  elif [ "$mode" = "port" ]; then
    port_val="$(get_env PROXY_PORT)"; port_val="${port_val:-7890}"
    mkdir -p "$(dirname "$sb")"
    perl proxy/render-singbox.pl --mode port --port "$port_val" --out "$sb" >/dev/null \
      || fail ".env 中 PROXY_PORT 格式无效：$port_val"
    if [[ "$port_val" =~ ^[0-9]+$ ]]; then host="host.docker.internal"; prt="$port_val"
    else host="${port_val%%:*}"; prt="${port_val##*:}"; [ "$host" = "127.0.0.1" ] || [ "$host" = "localhost" ] && host="host.docker.internal"; fi
    set_env PROXY_URL "http://${host}:${prt}"
    record_proxy_applied
    echo "  ↻ 已根据 .env 中的 PROXY_PORT 自动更新代理端口配置：${port_val}"
  fi

  if [ -n "$(dc ps -q net 2>/dev/null)" ]; then
    dc up -d --force-recreate net >/dev/null 2>&1 || fail "重启透明网关容器失败"
    verify_net_killswitch
  fi
}

# 校验网关容器内的 nftables 硬件断流防火墙已挂载生效
verify_net_killswitch() {
  local _
  for _ in 1 2 3 4 5; do
    if dc exec -T net nft list table inet goldcage_killswitch >/dev/null 2>&1; then
      echo "  ✓ 内核级断网防漏防火墙（nftables Kill-Switch）自检通过：即使网关崩溃也 0 直连泄露"
      return 0
    fi
    sleep 0.4
  done
  echo "  ⚠ 未能确认网关 nftables 状态，请运行 mac/check.command 进一步自检"
}

# 构建镜像：在独立节点模式（宿主机无本机 VPN）下自动拉起临时 sing-box 构建桥接容器加速下载，构建完立即销毁
dc_build_with_outlet() {
  local mode p_url sb rc
  mode="$(get_env PROXY_MODE)"
  p_url="$(get_env PROXY_URL)"
  sb="$(instance_singbox_path)"
  if [ "$mode" != "node" ] && [ "$mode" != "custom" ] && [ -n "$p_url" ]; then
    dc build "$@"
    return $?
  fi
  echo "  正在通过已配置的独立节点启动临时构建加速桥（不依赖、不改动本机网络）..."
  if start_singbox_bridge "$sb"; then
    local b_url="http://host.docker.internal:${BRIDGE_PORT}"
    dc build \
      --build-arg "HTTP_PROXY=${b_url}" \
      --build-arg "HTTPS_PROXY=${b_url}" \
      --build-arg "http_proxy=${b_url}" \
      --build-arg "https_proxy=${b_url}" \
      "$@"
    rc=$?
    stop_singbox_bridge
    return $rc
  else
    echo "  ⚠ 临时构建桥启动失败，尝试直接构建..."
    dc build "$@"
    return $?
  fi
}

# 首次克隆仓库时：从模板生成默认实例的配置，并让用户选择本机代理端口或导入独立 VPN 节点链接
first_run_default() {
  local saved_env="${ENV_FILE:-.env}"
  ENV_FILE=".env"
  if [ ! -f .env ] && [ -f .env.example ]; then
    cp .env.example .env
    chmod 600 .env
  fi
  if [ ! -f proxy/sing-box.json ] && [ -f proxy/sing-box.json.example ]; then
    # 如果用户在首次启动前就已经手工在 .env 填好了 PROXY_MODE=node + PROXY_NODE_URL，直接按 .env 生成
    if [ "$(get_env PROXY_MODE)" = "node" ] && [ -n "$(get_env PROXY_NODE_URL)" ]; then
      sync_outlet_from_env
    else
      local tmp; tmp="$(mktemp)"
      cp proxy/sing-box.json.example "$tmp"
      if [ "${AUTO_DEPLOY:-0}" = "1" ]; then
        auto_configure_proxy "$tmp"
      else
        echo
        echo "【首次配置：网络出口方式】"
        echo "  容器的全部流量会经内置 sing-box 透明网关 + 内核断流开关 100% 全局转发（断线即断网，绝不漏真实 IP）。"
        configure_outlet_interactive "$tmp" 7890
      fi
      chmod 644 "$tmp"
      mv "$tmp" proxy/sing-box.json
      record_proxy_applied
    fi
  elif [ "${AUTO_DEPLOY:-0}" = "1" ] && { [ -n "${AUTO_PROXY:-}" ] || [ -n "${AUTO_NODE:-}" ]; } && [ -f proxy/sing-box.json ]; then
    auto_configure_proxy "proxy/sing-box.json"
  fi
  ENV_FILE="$saved_env"
}

# 读取当前实例 sing-box.json 的上游 SOCKS5 地址（仅当出站类型为 socks 且无账密时可用；独立节点模式返回失败由桥接器接管）
instance_proxy_addr() {
  local sb ob_type host port has_user
  sb="$(instance_singbox_path)"
  [ -f "$sb" ] || return 1
  ob_type="$(sed -nE '/"outbounds"/,/\}/ s/.*"type":[[:space:]]*"([^"]*)".*/\1/p' "$sb" | head -n1)"
  [ "$ob_type" = "socks" ] || return 1
  has_user="$(sed -nE '/"outbounds"/,/\}/ s/.*"username":[[:space:]]*"([^"]+)".*/\1/p' "$sb" | head -n1)"
  [ -z "$has_user" ] || return 1
  host="$(sed -nE '/"outbounds"/,/\}/ s/.*"server":[[:space:]]*"([^"]*)".*/\1/p' "$sb" | head -n1)"
  port="$(sed -nE '/"outbounds"/,/\}/ s/.*"server_port":[[:space:]]*([0-9]+).*/\1/p' "$sb" | head -n1)"
  [ -n "$port" ] || return 1
  [ -z "$host" ] || [ "$host" = "host.docker.internal" ] && host="127.0.0.1"
  printf '%s:%s' "$host" "$port"
}

# 根据国家代码 + IANA 时区，计算保持纯英文前提下匹配的 POSIX LANG（en_*.UTF-8）
compute_english_lang() {
  local cc="$1" tz="$2"
  cc="$(printf '%s' "$cc" | tr '[:lower:]' '[:upper:]')"
  [ "$cc" = "UK" ] && cc="GB"
  case "$cc" in
    US|GB|SG|AU|CA|HK|IE|NZ|PH|ZA|DK|BW|SC|ZW)
      printf 'en_%s.UTF-8' "$cc"; return 0 ;;
  esac
  case "$tz" in
    Europe/*|Africa/*|Indian/*|Australia/*)
      printf 'en_GB.UTF-8'; return 0 ;;
  esac
  case "$cc" in
    AT|DE|FR|NL|CH|BE|LU|SE|NO|FI|IT|ES|PT|PL|CZ|HU|RO|GR|IN|MY|TH|ID|VN|AE|IL|TR)
      printf 'en_GB.UTF-8'; return 0 ;;
  esac
  printf 'en_US.UTF-8'
}

country_from_host_tz() {
  local tz="$1" cc=""
  [ -z "$tz" ] && return 1
  if [ -r /usr/share/zoneinfo/zone.tab ]; then
    cc="$(awk -v t="$tz" '$1 !~ /^#/ && $3 == t { print $1; exit }' /usr/share/zoneinfo/zone.tab)"
  fi
  [ -n "$cc" ] && printf '%s' "$cc"
}

# 判断国家/地区代码是否属于 Claude 官方不支持地区（参见 anthropic.com/supported-countries）
is_claude_unsupported_cc() {
  local cc
  cc="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]')"
  case "$cc" in
    CN|HK|MO|RU|BY|IR|KP|CU|SY|VE|MM|AF|SD|SS|SO|LY|YE|ER|CF|CD|ML|NI) return 0 ;;
    *) return 1 ;;
  esac
}

country_cn_name() {
  local cc
  cc="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]')"
  case "$cc" in
    CN) printf '中国大陆' ;; HK) printf '中国香港' ;; MO) printf '中国澳门' ;;
    RU) printf '俄罗斯' ;;   BY) printf '白俄罗斯' ;; IR) printf '伊朗' ;;
    KP) printf '朝鲜' ;;     CU) printf '古巴' ;;     SY) printf '叙利亚' ;;
    VE) printf '委内瑞拉' ;; MM) printf '缅甸' ;;     AF) printf '阿富汗' ;;
    *)  printf '%s' "$cc" ;;
  esac
}

# 判断是否为合法的「具体城市级」IANA 时区（Continent/City），排除 UTC / GMT / Etc/* 等笼统值
is_valid_city_tz() {
  local tz="${1:-}"
  [ -n "$tz" ] || return 1
  case "$tz" in
    UTC|GMT*|Universal|Zulu|Factory|localtime|Etc/*|SystemV/*) return 1 ;;
    */*) ;;
    *) return 1 ;;
  esac
  if [ -d /usr/share/zoneinfo ] && [ ! -f "/usr/share/zoneinfo/$tz" ]; then
    return 1
  fi
  return 0
}

# 跨时区大国（美/加/澳等）按具体城市与州/省反推精确城市时区
tz_from_subdivision() {
  local cc reg city key
  cc="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]')"
  reg="$(printf '%s' "${2:-}" | tr '[:upper:]' '[:lower:]')"
  city="$(printf '%s' "${3:-}" | tr '[:upper:]' '[:lower:]')"
  key="${city},${reg}"
  case "$cc" in
    US)
      case "$key" in
        *honolulu*|*hawaii*) printf 'Pacific/Honolulu'; return 0 ;;
        *anchorage*|*fairbanks*|*juneau*|*alaska*) printf 'America/Anchorage'; return 0 ;;
        *phoenix*|*tucson*|*scottsdale*|*mesa*|*arizona*) printf 'America/Phoenix'; return 0 ;;
        *denver*|*boulder*|*colorado*|*salt\ lake*|*utah*|*albuquerque*|*new\ mexico*|*boise*|*idaho*|*montana*|*wyoming*) printf 'America/Denver'; return 0 ;;
        *chicago*|*illinois*|*dallas*|*richardson*|*plano*|*houston*|*austin*|*san\ antonio*|*texas*|*minneapolis*|*minnesota*|*st.\ louis*|*kansas\ city*|*missouri*|*new\ orleans*|*louisiana*|*milwaukee*|*wisconsin*|*nashville*|*memphis*|*tennessee*|*oklahoma*|*iowa*|*arkansas*|*alabama*|*mississippi*|*nebraska*) printf 'America/Chicago'; return 0 ;;
        *indianapolis*|*indiana*) printf 'America/Indiana/Indianapolis'; return 0 ;;
        *detroit*|*michigan*) printf 'America/Detroit'; return 0 ;;
        *new\ york*|*manhattan*|*brooklyn*|*buffalo*|*new\ jersey*|*newark*|*clifton*|*secaucus*|*piscataway*|*ashburn*|*reston*|*virginia*|*miami*|*orlando*|*tampa*|*jacksonville*|*florida*|*atlanta*|*georgia*|*boston*|*massachusetts*|*philadelphia*|*pittsburgh*|*pennsylvania*|*washington,\ d*|*district\ of\ columbia*|*charlotte*|*raleigh*|*north\ carolina*|*south\ carolina*|*columbus*|*cleveland*|*ohio*|*baltimore*|*maryland*|*connecticut*|*delaware*|*maine*|*new\ hampshire*|*rhode\ island*|*vermont*|*west\ virginia*) printf 'America/New_York'; return 0 ;;
        *los\ angeles*|*san\ jose*|*san\ francisco*|*fremont*|*santa\ clara*|*sunnyvale*|*mountain\ view*|*palo\ alto*|*san\ diego*|*sacramento*|*irvine*|*california*|*seattle*|*spokane*|*washington*|*portland*|*hillsboro*|*oregon*|*las\ vegas*|*reno*|*nevada*) printf 'America/Los_Angeles'; return 0 ;;
      esac ;;
    CA)
      case "$key" in
        *vancouver*|*victoria*|*british\ columbia*) printf 'America/Vancouver'; return 0 ;;
        *calgary*|*edmonton*|*alberta*) printf 'America/Edmonton'; return 0 ;;
        *regina*|*saskatoon*|*saskatchewan*) printf 'America/Regina'; return 0 ;;
        *winnipeg*|*manitoba*) printf 'America/Winnipeg'; return 0 ;;
        *halifax*|*nova\ scotia*|*new\ brunswick*|*prince\ edward*) printf 'America/Halifax'; return 0 ;;
        *st.\ john*|*newfoundland*) printf 'America/St_Johns'; return 0 ;;
        *toronto*|*ottawa*|*ontario*|*montreal*|*quebec*) printf 'America/Toronto'; return 0 ;;
      esac ;;
    AU)
      case "$key" in
        *perth*|*western\ australia*) printf 'Australia/Perth'; return 0 ;;
        *brisbane*|*gold\ coast*|*queensland*) printf 'Australia/Brisbane'; return 0 ;;
        *adelaide*|*south\ australia*) printf 'Australia/Adelaide'; return 0 ;;
        *darwin*|*northern\ territory*) printf 'Australia/Darwin'; return 0 ;;
        *hobart*|*tasmania*) printf 'Australia/Hobart'; return 0 ;;
        *melbourne*|*victoria*) printf 'Australia/Melbourne'; return 0 ;;
        *sydney*|*new\ south\ wales*|*canberra*|*capital\ territory*) printf 'Australia/Sydney'; return 0 ;;
      esac ;;
  esac
  return 1
}

clean_geo_label() {
  printf '%s' "${1:-}" | tr -d '"'\''`\\$|;#\r\n' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'
}

format_city_label() {
  local city reg
  city="$(clean_geo_label "${1:-}")"
  reg="$(clean_geo_label "${2:-}")"
  if [ -n "$city" ] && [ -n "$reg" ] && [ "$city" != "$reg" ]; then
    printf '%s, %s' "$city" "$reg"
  elif [ -n "$city" ]; then
    printf '%s' "$city"
  else
    printf '%s' "$reg"
  fi
}

json_str_field() {
  printf '%s\n' "$1" | tr '{},' '\n\n\n' | sed -nE "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"([^\"]*)\".*/\1/p" | head -n1 | sed 's#\\/#/#g'
}

# 经当前实例的网络出口（兼容本机代理端口模式与独立 VPN 节点直连模式）并发查询 3 个独立 GeoIP 源，
# 做「城市级优先 + 多源多数投票」匹配，精确识别出口 IP 实际所在的【具体城市 -> 该城市所属 IANA 时区】。
# 结果写入 PROBED_IP / PROBED_CC / PROBED_TZ / PROBED_CITY
probe_proxy_geoip() {
  local proxy="" sb dcid started_bridge=0 tmpdir f1 f2 f3 i j raw ip cc tz city reg loc has_city n=0 best_idx=0 best_votes=0 votes
  PROBED_IP=""; PROBED_CC=""; PROBED_TZ=""; PROBED_CITY=""

  # 1) 若 desktop 容器已在运行，直接从容器内经 net(tun0) 实测真实出口（兼容所有节点协议且零额外开销）
  dcid="$(dc ps -q desktop 2>/dev/null || true)"
  tmpdir="$(mktemp -d 2>/dev/null || echo "/tmp/gc-geo-$$")"
  mkdir -p "$tmpdir"
  f1="$tmpdir/1"; f2="$tmpdir/2"; f3="$tmpdir/3"

  if [ -n "$dcid" ] && [ "$(docker inspect -f '{{.State.Running}}' "$dcid" 2>/dev/null)" = "true" ]; then
    ( dc exec -T desktop curl -fsSL -m 5 https://ipinfo.io/json >"$f1" 2>/dev/null || true ) &
    ( dc exec -T desktop curl -fsSL -m 5 https://ipwho.is/ >"$f2" 2>/dev/null || true ) &
    ( dc exec -T desktop curl -fsSL -m 5 https://get.geojs.io/v1/ip/geo.json >"$f3" 2>/dev/null || true ) &
    wait
  else
    # 2) 容器未运行时：端口模式直接走宿主机 SOCKS5，独立节点/自定义模式拉起临时 sing-box 桥探测完即销毁
    proxy="$(instance_proxy_addr || true)"
    if [ -z "$proxy" ]; then
      sb="$(instance_singbox_path)"
      if start_singbox_bridge "$sb"; then
        proxy="127.0.0.1:${BRIDGE_PORT}"
        started_bridge=1
      fi
    fi
    if [ -z "$proxy" ]; then
      rm -rf "$tmpdir"
      return 1
    fi
    ( curl -fsSL -m 5 --socks5-hostname "$proxy" https://ipinfo.io/json >"$f1" 2>/dev/null || true ) &
    ( curl -fsSL -m 5 --socks5-hostname "$proxy" https://ipwho.is/ >"$f2" 2>/dev/null || true ) &
    ( curl -fsSL -m 5 --socks5-hostname "$proxy" https://get.geojs.io/v1/ip/geo.json >"$f3" 2>/dev/null || true ) &
    wait
    [ "$started_bridge" = 1 ] && stop_singbox_bridge
  fi

  local -a c_ip c_cc c_tz c_loc c_city

  for i in 1 2 3; do
    ip=""; cc=""; tz=""; city=""; reg=""
    raw="$(cat "$tmpdir/$i" 2>/dev/null || true)"
    [ -n "$raw" ] || continue
    case "$i" in
      1)
        ip="$(json_str_field "$raw" ip)"
        cc="$(json_str_field "$raw" country)"
        tz="$(json_str_field "$raw" timezone)"
        city="$(json_str_field "$raw" city)"
        reg="$(json_str_field "$raw" region)" ;;
      2)
        printf '%s' "$raw" | grep -qE '"success"[[:space:]]*:[[:space:]]*true' || continue
        ip="$(json_str_field "$raw" ip)"
        cc="$(json_str_field "$raw" country_code)"
        tz="$(printf '%s\n' "$raw" | tr '{},' '\n\n\n' | sed -nE 's/.*"id"[[:space:]]*:[[:space:]]*"([A-Za-z_]+\/[A-Za-z0-9_\/+-]+)".*/\1/p' | head -n1 | sed 's#\\/#/#g')"
        city="$(json_str_field "$raw" city)"
        reg="$(json_str_field "$raw" region)" ;;
      3)
        ip="$(json_str_field "$raw" ip)"
        cc="$(json_str_field "$raw" country_code)"
        tz="$(json_str_field "$raw" timezone)"
        city="$(json_str_field "$raw" city)"
        reg="$(json_str_field "$raw" region)" ;;
    esac

    cc="$(printf '%s' "$cc" | tr '[:lower:]' '[:upper:]')"
    [ "$cc" = "UK" ] && cc="GB"
    [[ "$cc" =~ ^[A-Z]{2}$ ]] || continue
    [ -n "$ip" ] || continue

    if ! is_valid_city_tz "$tz"; then
      tz="$(tz_from_subdivision "$cc" "$reg" "$city" || true)"
    fi
    is_valid_city_tz "$tz" || continue

    loc="$(format_city_label "$city" "$reg")"
    has_city=0
    [ -n "$city" ] && has_city=1

    n=$((n + 1))
    c_ip[$n]="$ip"
    c_cc[$n]="$cc"
    c_tz[$n]="$tz"
    c_loc[$n]="$loc"
    c_city[$n]="$has_city"
  done
  rm -rf "$tmpdir"

  [ "$n" -gt 0 ] || return 1

  # 第一优先级：解析出了具体城市（has_city=1）的候选里，按 (国家+城市时区) 多数投票选出共识结果
  for ((i = 1; i <= n; i++)); do
    [ "${c_city[$i]}" = "1" ] || continue
    votes=0
    for ((j = 1; j <= n; j++)); do
      if [ "${c_cc[$j]}" = "${c_cc[$i]}" ] && [ "${c_tz[$j]}" = "${c_tz[$i]}" ]; then
        votes=$((votes + 1))
      fi
    done
    if [ "$votes" -gt "$best_votes" ]; then
      best_votes="$votes"
      best_idx="$i"
    fi
  done

  # 第二优先级：3 个库均未返回城市名时，在合法城市级 IANA 时区里按多数投票选择
  if [ "$best_idx" -eq 0 ]; then
    for ((i = 1; i <= n; i++)); do
      votes=0
      for ((j = 1; j <= n; j++)); do
        if [ "${c_cc[$j]}" = "${c_cc[$i]}" ] && [ "${c_tz[$j]}" = "${c_tz[$i]}" ]; then
          votes=$((votes + 1))
        fi
      done
      if [ "$votes" -gt "$best_votes" ]; then
        best_votes="$votes"
        best_idx="$i"
      fi
    done
  fi

  [ "$best_idx" -gt 0 ] || return 1
  PROBED_IP="${c_ip[$best_idx]}"
  PROBED_CC="${c_cc[$best_idx]}"
  PROBED_TZ="${c_tz[$best_idx]}"
  PROBED_CITY="${c_loc[$best_idx]}"
  [ -n "$PROBED_IP" ] && [ -n "$PROBED_CC" ] && [ -n "$PROBED_TZ" ]
}

block_and_stop_if_running() {
  local msg="$1"
  if [ -n "$(dc ps -q desktop 2>/dev/null)" ]; then
    dc stop desktop >/dev/null 2>&1 || true
    echo "  （已同步暂停后台桌面容器，防止后台请求经未确认的出口发出；数据完全保留）"
  fi
  fail "$msg"
}

# 出口 IP 安全守卫与初始地区永久锁定：
# 1) 首次构建/初始化时按代理出口 IP 自动对齐时区与地区（语言保持纯英文），并永久锁定不再改动；
# 2) 若出口 IP 属于 Claude 官方不支持地区（CN/HK/MO/RU 等），立即警告并默认阻断；
# 3) 后续每次启动/打开时，若检测到出口 IP 与上次锁定的 BOX_LOCKED_IP 不一致，立即警告并先阻断启动，用户确认接受风险后才放行（容器内部已构建环境绝不改动）。
# 用法：check_and_lock_region_ip [--check-only]
# shellcheck disable=SC2120
check_and_lock_region_ip() {
  local mode="${1:-}" cur_tz cur_cc cur_city cur_lang locked_ip lang ans unsupported=0 probed_place locked_place
  cur_tz="$(get_env BOX_TZ)"
  cur_cc="$(get_env BOX_COUNTRY)"
  cur_city="$(get_env BOX_CITY)"
  cur_lang="$(get_env BOX_LANG)"
  locked_ip="$(get_env BOX_LOCKED_IP)"

  if ! probe_proxy_geoip; then
    if [ "$mode" = "--check-only" ]; then
      echo "  ⚠ 未能通过代理探测当前出口 IP（--check 模式跳过阻断）"
      return 0
    fi
    echo
    echo "  ⚠ 警告：未能通过代理探测到当前出口 IP（代理软件可能未启动、端口未通或节点超时）！"
    if [ ! -t 0 ] || [ "${AUTO_DEPLOY:-0}" = "1" ]; then
      block_and_stop_if_running "无法验证代理出口 IP，已自动阻断启动"
    fi
    read -r -p "  是否仍要强制继续启动？(y/N，直接回车取消并阻断)：" ans
    case "$ans" in
      [yY]*) return 0 ;;
      *) block_and_stop_if_running "已阻断启动，请确认代理节点正常后再试" ;;
    esac
  fi

  if is_claude_unsupported_cc "$PROBED_CC"; then
    unsupported=1
    echo
    echo "  🚨 严重警告：检测到当前代理出口 IP（${PROBED_IP} · ${PROBED_CC} $(country_cn_name "$PROBED_CC")）属于 Claude 官方不受支持的地区！"
    echo "     （不支持地区含中国大陆 CN、香港 HK、澳门 MO、俄罗斯 RU 等，详见 anthropic.com/supported-countries）"
    echo "     使用该出口极易导致无法登录或触发账号风控封禁（常见原因：选了香港节点，或代理未开全局模式导致分流直连）。"
    if [ "$mode" = "--check-only" ]; then
      fail "检测到不受支持的代理出口地区（${PROBED_CC}），请切换代理节点后再构建"
    fi
    if [ ! -t 0 ] || [ "${AUTO_DEPLOY:-0}" = "1" ]; then
      block_and_stop_if_running "检测到不受支持的代理出口地区（${PROBED_CC}），已自动阻断启动。请提醒用户切换至美国、新加坡、英国、日本、欧盟等受支持节点并开启全局模式"
    fi
    read -r -p "  已阻断本次启动。如你明确知晓并接受风险仍要强制打开，请输入 yes（直接回车取消）：" ans
    if [ "$ans" != "yes" ]; then
      block_and_stop_if_running "已取消启动。请切换至美国、新加坡、英国、日本、欧盟等受支持地区节点并开启全局模式后重试"
    fi
  fi

  probed_place="${PROBED_CITY:+${PROBED_CITY}, }${PROBED_CC}"

  # 情况 A：首次构建/初始化（环境尚未锁定）→ 按出口 IP 所在具体城市匹配城市时区与英文地区并永久锁定
  if [ -z "$cur_tz" ] || [ "$cur_tz" = "auto" ]; then
    lang="$(compute_english_lang "$PROBED_CC" "$PROBED_TZ")"
    set_env BOX_COUNTRY "$PROBED_CC"
    set_env BOX_CITY "$PROBED_CITY"
    set_env BOX_TZ "$PROBED_TZ"
    set_env BOX_LANG "$lang"
    [ "$unsupported" = 0 ] && set_env BOX_LOCKED_IP "$PROBED_IP"
    echo "  ✓ 已按代理出口 IP 所在城市（${PROBED_IP} · ${probed_place}）匹配并永久锁定环境：城市时区 ${PROBED_TZ}，地区/语言 ${lang}（纯英文，后续不再变动）"
    return 0
  fi

  # 情况 B：环境已构建锁定 → 绝不改动已有的 BOX_TZ / BOX_COUNTRY / BOX_LANG（仅兼容旧版 .env 补齐缺失字段一次）
  if [ -z "$cur_cc" ] || [ "$cur_cc" = "auto" ]; then
    cur_cc="$(country_from_host_tz "$cur_tz" || echo US)"
    set_env BOX_COUNTRY "$cur_cc"
  fi
  if [ -z "$cur_lang" ] || [ "$cur_lang" = "auto" ]; then
    cur_lang="$(compute_english_lang "$cur_cc" "$cur_tz")"
    set_env BOX_LANG "$cur_lang"
  fi
  locked_place="${cur_city:+${cur_city}, }${cur_cc}"

  if [ -z "$locked_ip" ]; then
    # 旧实例升级首次记录基准 IP：若当前出口国家或城市时区与原有锁定环境不一致，也先告警确认
    if { [ "$PROBED_CC" != "$cur_cc" ] || [ "$PROBED_TZ" != "$cur_tz" ]; } && [ "$mode" != "--check-only" ]; then
      echo
      echo "  ⚠ 警告：当前代理出口位置（${PROBED_IP} · ${probed_place} / ${PROBED_TZ}）与本实例锁定的环境（${locked_place} / ${cur_tz}）不一致！"
      echo "    （为保护账号指纹稳定，已构建好的容器内部环境 ${cur_tz} 不会被修改）"
      if [ ! -t 0 ] || [ "${AUTO_DEPLOY:-0}" = "1" ]; then
        block_and_stop_if_running "出口城市时区（${PROBED_CC} / ${PROBED_TZ}）与实例锁定环境（${cur_cc} / ${cur_tz}）不一致，已自动阻断"
      fi
      read -r -p "  是否接受此次出口风险并继续打开？(y/N，直接回车取消并阻断)：" ans
      case "$ans" in
        [yY]*) ;;
        *) block_and_stop_if_running "已阻断启动。请切回 ${locked_place}（${cur_tz}）代理节点后再启动" ;;
      esac
    elif [ -z "$cur_city" ] && [ -n "$PROBED_CITY" ] && [ "$PROBED_CC" = "$cur_cc" ] && [ "$PROBED_TZ" = "$cur_tz" ]; then
      cur_city="$PROBED_CITY"
      set_env BOX_CITY "$cur_city"
      locked_place="${cur_city}, ${cur_cc}"
    fi
    [ "$unsupported" = 0 ] && set_env BOX_LOCKED_IP "$PROBED_IP"
    echo "  ✓ 代理出口校验通过并已锁定基准 IP：${PROBED_IP}（环境保持 ${locked_place} / ${cur_tz} / ${cur_lang} 不变）"
    return 0
  fi

  if [ "$PROBED_IP" != "$locked_ip" ]; then
    if [ "$mode" = "--check-only" ]; then
      echo "  ⚠ 提示：当前代理出口 IP（${PROBED_IP} · ${probed_place}）与锁定记录（${locked_ip}）不同（--check 模式仅检查构建）"
      return 0
    fi
    echo
    echo "  ⚠ 警告：检测到代理出口 IP 已发生变化，已先阻断本次启动以保护账号安全！"
    echo "    · 原锁定出口 IP：${locked_ip}（锁定环境：${locked_place} · ${cur_tz} · ${cur_lang}）"
    echo "    · 当前新出口 IP：${PROBED_IP}（当前城市位置：${probed_place} · ${PROBED_TZ}）"
    echo "    （注：若确认继续，容器内部已构建好的地区与城市时区 ${cur_tz} 仍将保持锁定不变）"
    if [ ! -t 0 ] || [ "${AUTO_DEPLOY:-0}" = "1" ]; then
      block_and_stop_if_running "代理出口 IP 已变化（${locked_ip} → ${PROBED_IP}），已自动阻断；请在终端交互确认或切回原节点"
    fi
    read -r -p "  是否接受本次 IP 变更风险并继续打开？(y/N，直接回车取消并阻断)：" ans
    case "$ans" in
      [yY]*)
        [ "$unsupported" = 0 ] && set_env BOX_LOCKED_IP "$PROBED_IP"
        echo "  ✓ 已确认接受新出口 IP（${PROBED_IP}），容器环境保持 ${locked_place} / ${cur_tz} / ${cur_lang} 不变"
        return 0 ;;
      *)
        block_and_stop_if_running "已阻断启动。请切回原代理节点（${locked_ip}）后再重新启动" ;;
    esac
  fi

  if [ -z "$cur_city" ] && [ -n "$PROBED_CITY" ] && [ "$PROBED_CC" = "$cur_cc" ] && [ "$PROBED_TZ" = "$cur_tz" ]; then
    cur_city="$PROBED_CITY"
    set_env BOX_CITY "$cur_city"
    locked_place="${cur_city}, ${cur_cc}"
  fi
  echo "  ✓ 代理出口 IP 校验一致：${PROBED_IP}（${locked_place} · ${cur_tz}）"
  return 0
}

# Docker 虚拟机里有 DMI 硬件信息时，启用伪造覆盖层（对所有实例生效）
apply_dmi_override() {
  local img
  rm -f compose.override.yaml
  img="$(get_env DESKTOP_IMAGE)"; img="${img:-goldcage-desktop:latest}"
  if docker run --rm --entrypoint test "$img" -d /sys/devices/virtual/dmi/id 2>/dev/null; then
    cp compose.dmi.yaml compose.override.yaml
  fi
}

# 项目改名前（ClaudeBox）的默认实例，容器属于 compose 项目 claudebox。启动新项目前先移除旧容器，
# 否则两套会抢同一个端口。数据卷是 external 的，不会被删除。
legacy_running() { [ "$INSTANCE" = default ] && [ -n "$(docker ps -aq --filter label=com.docker.compose.project=claudebox 2>/dev/null)" ]; }
legacy_down() {
  if legacy_running; then
    echo "  发现改名前的旧容器（项目 claudebox），先移除（数据卷保留）..."
    docker compose -p claudebox --env-file "$ENV_FILE" down >/dev/null 2>&1 || true
  fi
}

# 用独立窗口打开桌面（NO_BROWSER=1 时不打开）：优先 Chrome / Edge / Chromium，以支持无缝双向剪贴板
open_desktop() {
  [ "${NO_BROWSER:-0}" = 1 ] && return 0
  if [ -d "/Applications/Google Chrome.app" ]; then
    open -na "Google Chrome" --args "--app=http://127.0.0.1:$1"
  elif [ -d "/Applications/Microsoft Edge.app" ]; then
    open -na "Microsoft Edge" --args "--app=http://127.0.0.1:$1"
  elif [ -d "/Applications/Chromium.app" ]; then
    open -na "Chromium" --args "--app=http://127.0.0.1:$1"
  else
    echo "  ⚠ 未检测到 Chrome 或 Edge，已退回默认浏览器打开（Safari 会拦截自动读取剪贴板，建议安装 Chrome 或 Edge）。"
    open "http://127.0.0.1:$1"
  fi
}

# 自动完成容器到这台 Mac 的免密 SSH 公钥授权与 hostrun 配置（默认开启，已打通时快速跳过）
# 用法：ensure_hostrun [--force] [--keychain on|off]
# shellcheck disable=SC2120
ensure_hostrun() {
  local force=0 kc="" hr skip_ans pub ak d map_args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --force) force=1; shift ;;
      --keychain) kc="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done

  hr="$(get_env HOSTRUN_ENABLED)"
  if [ "$hr" = "0" ] && [ "$force" -eq 0 ]; then
    return 0
  fi

  # 快速检查：如果已经配好且免密 SSH 正常，不重复执行完整初始化（--force 时除外）
  if [ "$force" -eq 0 ] && nc -z -G 2 127.0.0.1 22 >/dev/null 2>&1 \
     && dc exec -T -u abc desktop test -f /config/.config/claude-vm-hostrun/env >/dev/null 2>&1 \
     && dc exec -T -u abc desktop ssh -n -o BatchMode=yes -o ConnectTimeout=3 host "echo ok" >/dev/null 2>&1; then
    echo "  ✓ 宿主机 SSH 互通（hostrun）已就绪"
    return 0
  fi

  if ! nc -z -G 2 127.0.0.1 22 >/dev/null 2>&1; then
    if [ ! -t 0 ] || [ "${NO_BROWSER:-0}" = 1 ]; then
      echo "  ! 宿主机未开启「远程登录（SSH）」，暂未自动打通 hostrun（开启后运行 mac/hostrun.command 即可一键接通）"
      return 0
    fi
    echo
    echo "【开启宿主机远程登录（SSH）】"
    echo "  正在为你打开「系统设置 → 通用 → 共享」，请打开「远程登录」开关"
    echo "  （建议点右侧 ⓘ 勾选「允许远程用户完全磁盘访问」）。"
    echo "  开关打开后这里会在 1 秒内自动检测并继续；暂不开启请输入 s 回车跳过："
    open "x-apple.systempreferences:com.apple.Sharing-Settings.extension" >/dev/null 2>&1 || true
    while ! nc -z -G 1 127.0.0.1 22 >/dev/null 2>&1; do
      if read -r -t 1 skip_ans; then
        case "$skip_ans" in
          [sS]*)
            echo "  已跳过宿主机 SSH 对接，之后随时可双击 mac/hostrun.command 一键打通。"
            return 0 ;;
        esac
      fi
    done
    echo "  ✓ 检测到宿主机远程登录（22 端口）已开启"
  fi

  echo "正在自动打通宿主机 SSH 互通（hostrun）..."
  local _
  for _ in $(seq 1 30); do
    dc exec -T desktop id abc >/dev/null 2>&1 && break
    sleep 1
  done

  pub="$(dc exec -T -u abc desktop /usr/local/bin/box-hostrun-setup --print-pubkey --vm-name "${INSTANCE}" 2>/dev/null | tr -d '\r' | tail -n 1)"
  if [ -z "$pub" ]; then
    echo "  ! 未能读取容器 SSH 公钥，稍后可双击 mac/hostrun.command 重试"
    return 1
  fi

  mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
  ak="$HOME/.ssh/authorized_keys"
  touch "$ak" && chmod 600 "$ak"
  if ! grep -qF -- "$pub" "$ak" 2>/dev/null; then
    { [ -s "$ak" ] && echo; printf '%s\n' "$pub"; } >> "$ak"
    echo "  ✓ 已自动将实例 ${INSTANCE} 的 SSH 公钥加入宿主机 ~/.ssh/authorized_keys"
  fi

  d="$(get_env SKILLS_DIR)";    [ -n "$d" ] && map_args+=( "--map" "/skills=${d}" )
  d="$(get_env DESKTOP_DIR)";   [ -n "$d" ] && map_args+=( "--map" "/workspace/Desktop=${d}" )
  d="$(get_env DOWNLOADS_DIR)"; [ -n "$d" ] && map_args+=( "--map" "/workspace/Downloads=${d}" )
  d="$(get_env CODE_DIR)";      [ -n "$d" ] && map_args+=( "--map" "/workspace/code=${d}" )

  # 首次自动配置默认启用钥匙串支持（让 gh、lark-cli 等在 hostrun 下开箱可用）；之后重跑沿用已有设置
  if [ -z "$kc" ] && ! dc exec -T -u abc desktop test -f /config/.config/claude-vm-hostrun/env >/dev/null 2>&1; then
    kc="on"
  fi

  if dc exec -T -u abc desktop /usr/local/bin/box-hostrun-setup \
       --host-user "$(id -un)" \
       --vm-name "${INSTANCE}" \
       ${kc:+--keychain "$kc"} \
       ${map_args[@]+"${map_args[@]}"}; then
    [ "$hr" = "0" ] && set_env HOSTRUN_ENABLED 1
    return 0
  else
    echo "  ! hostrun 自动配置未完成，可根据上方提示排查后双击 mac/hostrun.command 重试"
    return 1
  fi
}

start_instance() {
  local port img t0 told
  instance_use "$1" || fail "没有这个实例：$1"
  sync_outlet_from_env
  port="$(get_env DESKTOP_PORT)"; port="${port:-3000}"
  echo
  echo "======== 实例 $INSTANCE ========"
  # 容器常驻后台：已经在运行也先校验出口 IP 是否变动或落入不支持地区，通过后再打开窗口
  if curl -s -o /dev/null -m 2 "http://127.0.0.1:$port"; then
    check_and_lock_region_ip
    echo "实例 $INSTANCE 已在运行，正在打开桌面..."
    ensure_hostrun
    open_desktop "$port"
    return 0
  fi
  setup_dirs
  ensure_identity
  check_and_lock_region_ip
  # 平时直接用本机已有的镜像启动，不检查更新（更新镜像请双击 mac/rebuild.command）；只有第一次没有镜像时才构建
  img="$(get_env DESKTOP_IMAGE)"; img="${img:-goldcage-desktop:latest}"
  if ! docker image inspect "$img" >/dev/null 2>&1; then
    echo "第一次运行要下载并构建桌面镜像（约 6 GB），通常需要 10–30 分钟，请不要关闭这个窗口。"
    dc_build_with_outlet || fail "镜像构建失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈"
  fi
  apply_dmi_override
  docker volume create "$(get_env DATA_VOLUME)" >/dev/null 2>&1 || true
  legacy_down
  dc up -d || fail "启动失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈"
  verify_net_killswitch
  echo "等待桌面就绪..."
  t0=$SECONDS; told=0
  while [ $((SECONDS - t0)) -lt 300 ]; do
    curl -s -o /dev/null -m 2 "http://127.0.0.1:$port" && break
    sleep 2
    if [ "$told" = 0 ] && [ $((SECONDS - t0)) -gt 30 ]; then
      echo "（新数据卷第一次启动时，要在桌面里装好 Claude Code，网络慢时需要几分钟）"; told=1
    fi
  done
  ensure_hostrun
  open_desktop "$port"
  echo "实例 $INSTANCE 已启动：http://127.0.0.1:$port"
}

# ---------- 桌面图标 ----------
# 第一次启动成功后，在桌面放一个「GoldCage 金丝笼」小程序，双击直接用 Chrome 的独立窗口打开桌面网页
# （Docker Desktop 开机自启、容器常驻后台，所以不经过脚本）。端口变了会自动更新；
# 用户自己删掉后不再放回（默认实例的 .env 里记 DESKTOP_SHORTCUT=1）；作者自用时不放。
# shellcheck disable=SC2016  # 生成的小程序里 $URL 要原样保留
desktop_app_script() {
  printf '%s\n' '#!/bin/bash' \
    '# GoldCage 桌面图标（由 mac/start.command 生成）：打开前先静默校验出口 IP，未变时直接用独立窗口打开，变化或异常时弹窗确认' \
    "URL='$1'" \
    "REPO='$2'" \
    'if [ -f "$REPO/.env" ] && [ -f "$REPO/proxy/sing-box.json" ]; then' \
    '  locked="$(grep -E "^BOX_LOCKED_IP=" "$REPO/.env" 2>/dev/null | tail -n1 | cut -d= -f2-)"' \
    '  raw="$(cd "$REPO" && docker compose exec -T desktop curl -fsSL -m 5 https://ipinfo.io/json 2>/dev/null || true)"' \
    '  if [ -z "$raw" ]; then' \
    '    ob_type="$(sed -nE "/\"outbounds\"/,/\}/ s/.*\"type\":[[:space:]]*\"([^\"]*)\".*/\1/p" "$REPO/proxy/sing-box.json" | head -n1)"' \
    '    if [ "$ob_type" = "socks" ]; then' \
    '      host="$(sed -nE "/\"outbounds\"/,/\}/ s/.*\"server\":[[:space:]]*\"([^\"]*)\".*/\1/p" "$REPO/proxy/sing-box.json" | head -n1)"' \
    '      port="$(sed -nE "/\"outbounds\"/,/\}/ s/.*\"server_port\":[[:space:]]*([0-9]+).*/\1/p" "$REPO/proxy/sing-box.json" | head -n1)"' \
    '      [ -z "$host" ] || [ "$host" = "host.docker.internal" ] && host="127.0.0.1"' \
    '      raw="$(curl -fsSL -m 5 --socks5-hostname "${host}:${port}" https://ipinfo.io/json 2>/dev/null || true)"' \
    '    fi' \
    '  fi' \
    '  ip="$(printf "%s\n" "$raw" | sed -nE "s/.*\"ip\"[[:space:]]*:[[:space:]]*\"([^\"]+)\".*/\1/p" | head -n1)"' \
    '  cc="$(printf "%s\n" "$raw" | sed -nE "s/.*\"country\"[[:space:]]*:[[:space:]]*\"([A-Z]{2})\".*/\1/p" | head -n1)"' \
    '  bad_msg=""' \
    '  case "$cc" in CN|HK|MO|RU|BY|IR|KP|CU|SY|VE|MM|AF|SD|SS|SO|LY|YE|ER|CF|CD|ML|NI)' \
    '    bad_msg="检测到当前出口地区（${ip} · ${cc}）属于 Claude 官方不支持的地区！继续打开极易触发风控封号。" ;;' \
    '  esac' \
    '  if [ -z "$bad_msg" ] && [ -n "$locked" ] && [ -n "$ip" ] && [ "$ip" != "$locked" ]; then' \
    '    bad_msg="检测到出口 IP 已发生变化：\n原锁定 IP：${locked}\n当前新 IP：${ip}（${cc}）\n（继续打开不会修改容器内已锁定的地区/城市时区）"' \
    '  elif [ -z "$ip" ]; then' \
    '    bad_msg="未能探测到当前网络出口 IP，节点或代理可能未连通。"' \
    '  fi' \
    '  if [ -n "$bad_msg" ]; then' \
    '    btn="$(osascript -e "button returned of (display dialog \"${bad_msg}\n\n是否接受风险继续打开？\" with title \"GoldCage 出口 IP 安全拦截\" buttons {\"阻断并取消\", \"接受风险打开\"} default button 1 with icon caution)" 2>/dev/null || echo "阻断并取消")"' \
    '    if [ "$btn" != "接受风险打开" ]; then' \
    '      (cd "$REPO" && docker compose stop desktop >/dev/null 2>&1 || true)' \
    '      exit 0' \
    '    fi' \
    '    if [ -n "$ip" ] && [ -z "$(case "$cc" in CN|HK|MO|RU|BY|IR|KP|CU|SY|VE|MM|AF|SD|SS|SO|LY|YE|ER|CF|CD|ML|NI) echo 1;; esac)" ]; then' \
    '      (cd "$REPO" && . mac/lib-dirs.sh && set_env BOX_LOCKED_IP "$ip") >/dev/null 2>&1 || true' \
    '    fi' \
    '  fi' \
    'fi' \
    'if [ -d "/Applications/Google Chrome.app" ]; then open -na "Google Chrome" --args "--app=$URL"' \
    'elif [ -d "/Applications/Microsoft Edge.app" ]; then open -na "Microsoft Edge" --args "--app=$URL"' \
    'elif [ -d "/Applications/Chromium.app" ]; then open -na "Chromium" --args "--app=$URL"' \
    'else open "$URL"; fi'
}

ensure_desktop_app() {
  local app="$HOME/Desktop/GoldCage 金丝笼.app" exe port want img saved="$ENV_FILE" isnew=1
  [ -d "$HOME/Desktop" ] || return 0
  if is_author; then return 0; fi
  exe="$app/Contents/MacOS/GoldCage"
  ENV_FILE=.env
  port="$(get_env DESKTOP_PORT)"
  want="$(desktop_app_script "http://127.0.0.1:${port:-3000}" "$PWD")"
  if [ -d "$app" ]; then
    isnew=0
    if [ "$(cat "$exe" 2>/dev/null)" = "$want" ]; then ENV_FILE="$saved"; return 0; fi
  elif [ -n "$(get_env DESKTOP_SHORTCUT)" ]; then
    ENV_FILE="$saved"; return 0
  fi
  rm -rf "$app"
  if ! mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"; then ENV_FILE="$saved"; return 0; fi
  cat > "$app/Contents/Info.plist" <<'EOS'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>GoldCage</string>
  <key>CFBundleDisplayName</key><string>GoldCage 金丝笼</string>
  <key>CFBundleIdentifier</key><string>local.goldcage.launcher</string>
  <key>CFBundleExecutable</key><string>GoldCage</string>
  <key>CFBundleIconFile</key><string>GoldCage</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOS
  printf '%s\n' "$want" > "$exe"
  chmod 755 "$exe"
  # 图标：sips 不能直接把 180px 的 PNG 转成 icns，先放大到 256px 再转
  img="$(mktemp -d)"
  sips -z 256 256 docs/assets/apple-touch-icon.png --out "$img/icon.png" >/dev/null 2>&1 \
    && sips -s format icns "$img/icon.png" --out "$app/Contents/Resources/GoldCage.icns" >/dev/null 2>&1 || true
  rm -rf "$img"
  touch "$app"
  set_env DESKTOP_SHORTCUT 1
  ENV_FILE="$saved"
  if [ "$isnew" = 1 ]; then echo "已在桌面放了「GoldCage 金丝笼」图标，以后双击它就能直接打开。"; fi
  return 0
}

# 在本机 /Applications/GoldCage.app（无写权限时退回 ~/Applications/GoldCage.app）安装原生启动器应用：
# 点击即可无黑框唤起独立 App 窗口，查看/创建多套隔离环境、导入节点链接并直接进入窗口操作 Claude。
install_goldcage_app() {
  local apps_dir="/Applications" app exe want img
  if [ ! -w "$apps_dir" ]; then
    apps_dir="$HOME/Applications"
    mkdir -p "$apps_dir" 2>/dev/null || return 0
  fi
  app="$apps_dir/GoldCage.app"
  exe="$app/Contents/MacOS/GoldCageLauncher"
  want="$(printf '%s\n' \
    '#!/bin/bash' \
    'export PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"' \
    "REPO='$PWD'" \
    'cd "$REPO" || exit 1' \
    'exec /bin/bash "$REPO/mac/launcher.command" >/tmp/goldcage-app.log 2>&1'
  )"

  if [ -d "$app" ] && [ "$(cat "$exe" 2>/dev/null)" = "$want" ]; then
    return 0
  fi

  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" || return 0
  cat > "$app/Contents/Info.plist" <<'EOS'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>GoldCage</string>
  <key>CFBundleDisplayName</key><string>GoldCage</string>
  <key>CFBundleIdentifier</key><string>local.goldcage.manager</string>
  <key>CFBundleExecutable</key><string>GoldCageLauncher</string>
  <key>CFBundleIconFile</key><string>GoldCage</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOS
  printf '%s\n' "$want" > "$exe"
  chmod 755 "$exe"
  img="$(mktemp -d)"
  sips -z 256 256 docs/assets/apple-touch-icon.png --out "$img/icon.png" >/dev/null 2>&1 \
    && sips -s format icns "$img/icon.png" --out "$app/Contents/Resources/GoldCage.icns" >/dev/null 2>&1 || true
  rm -rf "$img"
  touch "$app"
  echo "  ✓ 已在本机安装应用：${app}（启动台 / 程序坞 / Spotlight 直接打开 GoldCage 独立窗口操作 Claude）"
  return 0
}
