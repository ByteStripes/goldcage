#!/bin/bash
# 双击或在任意本机终端（Terminal / iTerm2 / Ghostty / Cursor / VS Code）运行：
# 直接在本机原生终端里操作容器内的官方 Claude Code CLI（无需打开浏览器远程桌面，无视频编码开销，零第三方 SDK 风控）。
#
# 用法：
#   mac/claude.command                         默认实例启动 claude（有多套实例且未传参时会提示选择）
#   mac/claude.command [实例名] [claude 参数…]  指定实例（如 mac/claude.command work -c）
#   mac/claude.command -C <目录> [claude 参数…] 指定工作目录（支持宿主机共享路径自动换算为容器 /workspace/*）
#   mac/claude.command --shell                 进入容器内清洗过环境变量的交互式 bash
CALLER_PWD="$PWD"
cd "$(dirname "$0")/.." || exit 1
REPO_ROOT="$PWD"
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh

NAME=""
SHELL_ONLY=0
USER_CWD=""
CLAUDE_ARGS=()

is_known_instance() {
  local target="$1" i
  [ -z "$target" ] && return 1
  for i in $(instance_list); do
    [ "$i" = "$target" ] && return 0
  done
  return 1
}

if [ $# -gt 0 ] && [[ "${1:-}" != -* ]] && is_known_instance "$1"; then
  NAME="$1"
  shift
fi

while [ $# -gt 0 ]; do
  case "$1" in
    -i|--instance)
      [ $# -ge 2 ] || fail "$1 需要指定实例名"
      NAME="$2"; shift 2 ;;
    -C|--cwd)
      [ $# -ge 2 ] || fail "$1 需要指定目录"
      USER_CWD="$2"; shift 2 ;;
    --shell)
      SHELL_ONLY=1; shift ;;
    --)
      shift; CLAUDE_ARGS+=("$@"); break ;;
    *)
      CLAUDE_ARGS+=("$1"); shift ;;
  esac
done

first_run_default
ensure_docker
if [ -n "$NAME" ]; then
  PICKED="$NAME"
elif [ "${#CLAUDE_ARGS[@]}" -gt 0 ] || [ ! -t 0 ]; then
  PICKED="default"
else
  instance_pick ""
fi
instance_use "$PICKED" || fail "没有这个实例：$PICKED"

# 容器尚未运行时自动后台拉起（start_instance 内部会先校验出口 IP）；已运行时也在进入前校验出口 IP 是否变动或不受支持
if [ -z "$(dc ps -q desktop 2>/dev/null)" ] || [ "$(docker inspect -f '{{.State.Running}}' "$(dc ps -q desktop 2>/dev/null)" 2>/dev/null)" != "true" ]; then
  echo "实例 ${INSTANCE} 当前未运行，正在后台启动（不打开网页桌面）..."
  NO_BROWSER=1 start_instance "${INSTANCE}"
else
  check_and_lock_region_ip
  ensure_hostrun >/dev/null 2>&1 || true
fi

# 将宿主机共享路径自动换算为容器内挂载路径
map_to_container_cwd() {
  local p="$1" pair vm host
  [ -z "$p" ] && return 1
  case "$p" in
    /workspace/*|/workspace|/skills/*|/skills|/config/*|/config)
      printf '%s' "$p"; return 0 ;;
  esac
  if [ -d "$p" ]; then
    p="$(cd "$p" 2>/dev/null && pwd -P || printf '%s' "$p")"
  fi
  for pair in \
    "/workspace/code:$(get_env CODE_DIR)" \
    "/workspace/Desktop:$(get_env DESKTOP_DIR)" \
    "/workspace/Downloads:$(get_env DOWNLOADS_DIR)" \
    "/skills:$(get_env SKILLS_DIR)"; do
    vm="${pair%%:*}"
    host="${pair#*:}"
    [ -z "$host" ] && continue
    if [ -d "$host" ]; then
      host="$(cd "$host" 2>/dev/null && pwd -P || printf '%s' "$host")"
    fi
    host="${host%/}"
    if [ "$p" = "$host" ]; then
      printf '%s' "$vm"; return 0
    elif [[ "$p" == "$host/"* ]]; then
      printf '%s/%s' "$vm" "${p#"$host"/}"; return 0
    fi
  done
  return 1
}

TARGET_CWD=""
if [ -n "$USER_CWD" ]; then
  TARGET_CWD="$(map_to_container_cwd "$USER_CWD" || printf '%s' "$USER_CWD")"
elif [ "$CALLER_PWD" != "$HOME" ] && [ "$CALLER_PWD" != "$REPO_ROOT" ]; then
  TARGET_CWD="$(map_to_container_cwd "$CALLER_PWD" || true)"
fi
if [ -z "$TARGET_CWD" ]; then
  if [ -n "$(get_env CODE_DIR)" ]; then TARGET_CWD="/workspace/code"
  else TARGET_CWD="/config"; fi
fi

EXEC_FLAGS=(-u abc)
if [ ! -t 0 ] || [ ! -t 1 ]; then
  EXEC_FLAGS+=(-T)
fi
EXEC_FLAGS+=(-e "TERM=${TERM:-xterm-256color}")
[ -n "${COLORTERM:-}" ] && EXEC_FLAGS+=(-e "COLORTERM=${COLORTERM}")

# 内联与 /defaults/startwm.sh 及 /usr/local/bin/box-claude 一致的环境变量清洗，已运行的旧容器无需重建也能直接用
# shellcheck disable=SC2016
INNER_CMD='
for v in $(compgen -e); do
  case "$v" in
    SELKIES_*|BOX_*|HOST_*|TITLE|LICENSE_KEY|LSIO_*|S6_*|VIRTUAL_ENV|PUID|PGID|START_DOCKER|DISABLE_DRI3|NVIDIA_*|FAKE_UDEV_LIB)
      unset "$v" ;;
  esac
done
export HOME=/config USER=abc LOGNAME=abc
LANG="en_US.UTF-8"; LC_ALL="en_US.UTF-8"; LANGUAGE="en_US:en"
[ -r /etc/default/locale ] && . /etc/default/locale
TZ="$(cat /etc/timezone 2>/dev/null || true)"
export LANG="${LANG:-en_US.UTF-8}" LC_ALL="${LC_ALL:-$LANG}" LANGUAGE="${LANGUAGE:-en_US:en}" TZ="${TZ:-America/Los_Angeles}"
clean=""
IFS=: read -r -a parts <<<"${PATH:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}"
for p in "${parts[@]}"; do
  case "$p" in /lsiopy/bin|/command|/config/.local/bin|"") continue ;; esac
  clean="${clean:+$clean:}$p"
done
export PATH="/config/.local/bin${clean:+:$clean}"
target_cwd="$1"; shell_only="$2"; shift 2
if [ -d "$target_cwd" ]; then cd "$target_cwd" || cd /config; else cd /config; fi
if [ "$shell_only" = "1" ]; then
  exec /bin/bash -il "$@"
fi
if [ ! -x /config/.local/bin/claude ]; then
  echo "[GoldCage] 首次运行正在安装官方 Claude Code..." >&2
  curl -fsSL https://claude.ai/install.sh | bash || exit 1
fi
exec /config/.local/bin/claude "$@"
'

dc exec "${EXEC_FLAGS[@]}" desktop /bin/bash -c "$INNER_CMD" box-claude "$TARGET_CWD" "$SHELL_ONLY" ${CLAUDE_ARGS[@]+"${CLAUDE_ARGS[@]}"}
rc=$?

# Finder 双击打开（父进程是 Terminal.app / iTerm2 直接拉起且无额外参数）退出时若异常报错，保留窗口方便看原因
if [ "$rc" -ne 0 ] && [ -t 0 ] && [ "${#CLAUDE_ARGS[@]}" -eq 0 ]; then
  echo
  echo "进程退出码：$rc（按回车关闭）"
  read -r
fi
exit "$rc"
