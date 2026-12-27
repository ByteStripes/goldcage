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

  local cur_host def
  cur_host="$(sed -nE '/"outbounds"/,/\}/ s/.*"server": "([^"]*)".*/\1/p' "$dir/sing-box.json" | head -n1)"
  cur="$(sed -nE 's/.*"server_port": ([0-9]+).*/\1/p' "$dir/sing-box.json" | head -n1)"
  def="${cur:-7890}"
  if [ -n "$cur_host" ] && [ "$cur_host" != host.docker.internal ]; then def="${cur_host}:${def}"; fi
  echo
  echo "【实例 $name 的上游代理】"
  echo "  这套桌面的全部流量会经这个代理出去。不同实例可以用不同的代理（不同的出口）。"
  ask_proxy "$dir/sing-box.json" "$def"

  echo
  echo "  已创建实例 ${name}：端口 ${port}，主机名 $(get_env BOX_HOSTNAME)，数据卷 $(get_env DATA_VOLUME)"
  echo "  提示：每多开一套，建议在 Docker Desktop 里多分配 4–6 GB 内存，并按需调低 $dir/.env 里的 MEM_LIMIT。"
}

# ---------- 启动 ----------

ensure_docker() {
  if ! docker info >/dev/null 2>&1; then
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

# 询问上游代理，写进 <sing-box.json> 的出站和当前 $ENV_FILE 的 PROXY_URL（构建镜像时用）。
# 代理软件在这台 Mac 上只填端口；在局域网另一台电脑上填 IP:端口。填完从 Mac 这一侧试连一次。
# 用法：ask_proxy <sing-box.json> <回车时的默认值，例如 7890 或 192.168.1.10:7890>；结果说明放在 PROXY_SHOWN
ask_proxy() {
  local sb="$1" def="$2" ans yn host port test_host code
  echo "  代理软件装在这台 Mac 上：只填端口，例如 7890"
  echo "  代理在局域网另一台电脑上：填 IP:端口，例如 192.168.1.10:7890（那台电脑的代理要开启「允许局域网连接」）"
  while true; do
    read -r -p "  请输入代理（直接回车用 ${def}）：" ans || fail "没有读到输入，请双击 mac/start.command 运行"
    ans="${ans:-$def}"; ans="${ans// /}"; ans="${ans#*://}"; ans="${ans%/}"
    if [[ "$ans" =~ ^[0-9]{1,5}$ ]]; then
      host=host.docker.internal; port="$ans"
    elif [[ "$ans" =~ ^([A-Za-z0-9.-]+):([0-9]{1,5})$ ]]; then
      host="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[2]}"
    else
      echo "  ✗ 格式不对：只填端口（7890），或者填 IP:端口（192.168.1.10:7890）"; continue
    fi
    if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then echo "  ✗ 端口要在 1 到 65535 之间"; continue; fi
    # 容器里的 127.0.0.1 是容器自己，本机代理要经 host.docker.internal 访问
    case "$host" in localhost|127.0.0.1) host=host.docker.internal ;; esac
    test_host="$host"; [ "$host" = host.docker.internal ] && test_host=127.0.0.1
    printf '  正在测试代理...'
    code="$(curl -s -o /dev/null -m 8 -w '%{http_code}' --socks5-hostname "${test_host}:${port}" https://www.gstatic.com/generate_204 2>/dev/null)"
    if [ "$code" = 204 ]; then echo " 可以连通"; break; fi
    echo " 连不通"
    read -r -p "  请确认代理软件开着、端口没填错。直接回车重新填写，输入 y 仍然使用这个地址：" yn || fail "没有读到输入，请双击 mac/start.command 运行"
    case "$yn" in [yY]*) break ;; esac
  done
  # 只改出站那一段的 server（DNS 那段也有一个 server，不能动）
  sed -i '' -E "/\"outbounds\"/,/\}/ s/\"server\": \"[^\"]*\"/\"server\": \"${host}\"/" "$sb"
  sed -i '' -E "s/\"server_port\": [0-9]+/\"server_port\": ${port}/" "$sb"
  set_env PROXY_URL "http://${host}:${port}"
  if [ "$host" = host.docker.internal ]; then PROXY_SHOWN="本机端口 ${port}"; else PROXY_SHOWN="${host}:${port}"; fi
}

# 首次克隆仓库时：从模板生成默认实例的配置，并询问上游代理
first_run_default() {
  if [ ! -f .env ] && [ -f .env.example ]; then
    cp .env.example .env
    chmod 600 .env
  fi
  if [ ! -f proxy/sing-box.json ] && [ -f proxy/sing-box.json.example ]; then
    # 先写到临时文件，填完才放到位：中途关掉窗口的话，下次还会重新询问
    local tmp; tmp="$(mktemp)"
    cp proxy/sing-box.json.example "$tmp"
    echo
    echo "【首次配置：上游代理】"
    echo "  容器的全部流量会经 sing-box 透明网关转发到这个代理，它要同时支持 SOCKS5 和 HTTP（混合端口）。"
    ask_proxy "$tmp" 7890
    chmod 644 "$tmp"
    mv "$tmp" proxy/sing-box.json
    echo "  已写入上游代理：${PROXY_SHOWN}"
  fi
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
  port="$(get_env DESKTOP_PORT)"; port="${port:-3000}"
  echo
  echo "======== 实例 $INSTANCE ========"
  # 容器常驻后台：已经在运行就直接检查一次 hostrun 并打开窗口
  if curl -s -o /dev/null -m 2 "http://127.0.0.1:$port"; then
    echo "实例 $INSTANCE 已在运行，正在打开桌面..."
    ensure_hostrun
    open_desktop "$port"
    return 0
  fi
  setup_dirs
  ensure_identity
  # 平时直接用本机已有的镜像启动，不检查更新（更新镜像请双击 mac/rebuild.command）；只有第一次没有镜像时才构建
  img="$(get_env DESKTOP_IMAGE)"; img="${img:-goldcage-desktop:latest}"
  if ! docker image inspect "$img" >/dev/null 2>&1; then
    echo "第一次运行要下载并构建桌面镜像（约 6 GB），通常需要 10–30 分钟，请不要关闭这个窗口。"
    dc build || fail "镜像构建失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈"
  fi
  apply_dmi_override
  docker volume create "$(get_env DATA_VOLUME)" >/dev/null 2>&1 || true
  legacy_down
  dc up -d || fail "启动失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈"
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
    '# GoldCage 桌面图标（由 mac/start.command 生成）：直接用独立窗口打开 GoldCage 桌面' \
    "URL='$1'" \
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
  want="$(desktop_app_script "http://127.0.0.1:${port:-3000}")"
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
