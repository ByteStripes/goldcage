#!/bin/bash
# 目录与宿主机互通配置（被 lib-instance.sh 引入，start.command / config.command / hostrun.command 用到）
# 用法：source mac/lib-dirs.sh; setup_dirs [--force]
# 第一次运行、或保存的目录在这台电脑上不存在时询问；--force 强制重新询问。
# 结果保存在 .env 的 DATA_DIR、HOSTRUN_ENABLED 及 SKILLS_DIR / DESKTOP_DIR / DOWNLOADS_DIR / CODE_DIR 里。

ENV_FILE="${ENV_FILE:-.env}"   # 当前实例的配置文件，由 lib-instance.sh 切换

get_env() { grep -E "^$1=" "$ENV_FILE" 2>/dev/null | tail -n1 | cut -d= -f2-; }

set_env() {
  local tmp; tmp="$(mktemp)"
  awk -v k="$1" -v v="$2" '
    !done && $0 ~ "^#?" k "=" { print k "=" v; done = 1; next }
    { print }
    END { if (!done) print k "=" v }' "$ENV_FILE" > "$tmp" && mv "$tmp" "$ENV_FILE"
}

# 把终端里拖进来的路径整理干净：去掉首尾空格、引号、转义空格的反斜杠，展开 ~
clean_path() {
  local p="$1"
  p="${p#"${p%%[![:space:]]*}"}"; p="${p%"${p##*[![:space:]]}"}"
  p="${p#\"}"; p="${p%\"}"; p="${p#\'}"; p="${p%\'}"
  p="${p//\\ / }"
  [[ "$p" == "~"* ]] && p="$HOME${p:1}"
  p="${p%/}"
  printf '%s' "$p"
}

# ask_dir <.env 键名> <说明> <默认值> <是否允许留空用 Docker 内部存储: yes/no> <是否 --force> [<是否提醒用户名暴露: yes/no>]
ask_dir() {
  local key="$1" desc="$2" def="$3" allow_empty="$4" force="$5" warn_user="${6:-yes}" cur ans yn
  cur="$(get_env "$key")"
  if [ "$force" != "--force" ]; then
    if [ -n "$cur" ] && [ -d "$cur" ]; then return 0; fi
    if [ -z "$cur" ] && grep -qE "^$key=$" "$ENV_FILE" && [ "$allow_empty" = yes ]; then return 0; fi
  fi

  # 重新配置时，回车保留当前设置（前提是这个目录在这台电脑上存在）
  local keep="$def"
  if [ -n "$cur" ] && [ -d "$cur" ]; then keep="$cur"; fi
  if [ -z "$cur" ] && grep -qE "^$key=$" "$ENV_FILE" && [ "$allow_empty" = yes ]; then keep="-"; fi

  while true; do
    echo
    echo "【${desc}】"
    echo "  直接回车使用：$( [ "$keep" = "-" ] && echo "不挂载（空占位）" || echo "$keep" )"
    [ "$allow_empty" = yes ] && echo "  输入 - 表示不放在真机（容器内使用独立存储或空占位）"
    echo "  也可以把文件夹直接拖进这个窗口"
    read -r -p "  请输入目录路径：" ans
    ans="$(clean_path "$ans")"
    [ -z "$ans" ] && ans="$keep"

    if [ "$ans" = "-" ] && [ "$allow_empty" = yes ]; then
      set_env "$key" ""; echo "  已设置：不挂载真机目录"; return 0
    fi
    if [[ "$ans" != /* ]]; then echo "  ✗ 请输入完整路径（以 / 开头）"; continue; fi
    if [[ "$ans" != /Users/* && "$ans" != /Volumes/* ]]; then
      echo "  ✗ 目录必须在 /Users 或 /Volumes（外接硬盘）下面，否则 Docker 默认无法访问"
      continue
    fi
    if [ "$warn_user" = yes ] && [[ "$ans" == "$HOME"* || "$ans" == *"/$(id -un)/"* || "$ans" == *"/$(id -un)" ]]; then
      echo "  ⚠ 这个路径里含有本机用户名（$(id -un)），容器里能看到挂载路径，用户名会因此暴露。"
      read -r -p "  仍然使用？(y/N) " yn
      [[ "$yn" == [yY]* ]] || continue
    fi
    if ! mkdir -p "$ans" 2>/dev/null; then echo "  ✗ 无法创建这个目录，请换一个"; continue; fi
    set_env "$key" "$ans"
    echo "  已设置：$ans"
    return 0
  done
}

# 配置宿主机算力与共享目录互通（默认开启：大脑在容器，身体在宿主机）
setup_hostrun_dirs() {
  local force="${1:-}" hr cur_code cur_skills ans def_code def_skills
  hr="$(get_env HOSTRUN_ENABLED)"
  cur_code="$(get_env CODE_DIR)"
  cur_skills="$(get_env SKILLS_DIR)"

  if [ "$force" != "--force" ]; then
    # 明确关闭了互通：保持纯隔离
    if [ "$hr" = "0" ]; then return 0; fi
    # 已经配置过共享目录且目录存在：确保 HOSTRUN_ENABLED=1，不再重复打扰
    if [ -n "$cur_code" ] && [ -d "$cur_code" ] && [ -n "$cur_skills" ] && [ -d "$cur_skills" ]; then
      [ -n "$hr" ] || set_env HOSTRUN_ENABLED 1
      return 0
    fi
  fi

  echo
  echo "【宿主机算力与目录互通（hostrun，默认开启）】"
  echo "  开启后自动打通容器到这台 Mac 的免密 SSH："
  echo "  · 编译、转码（ffmpeg）、全局工具和 Skill 都交回真机满血运行（大脑在笼子，身体在真机）"
  echo "  · 自动映射真机的 ~/.agents/skills、桌面、下载和代码目录到容器 /skills 与 /workspace/*"
  echo "  （注：开启后容器对真机有完整命令权限；若需要完全不碰真机的纯隔离模式，请输入 n）"
  if [ "$hr" = "0" ]; then
    read -r -p "  是否开启宿主机互通？(Y/n，直接回车开启)：" ans
  else
    read -r -p "  是否开启宿主机互通？(Y/n，直接回车默认开启)：" ans
  fi

  if [[ "$ans" == [nN]* ]]; then
    set_env HOSTRUN_ENABLED 0
    set_env SKILLS_DIR ""
    set_env DESKTOP_DIR ""
    set_env DOWNLOADS_DIR ""
    set_env CODE_DIR ""
    echo "  已设为：纯隔离模式（不挂载真机工作目录、不开启 SSH 互通）"
    return 0
  fi

  set_env HOSTRUN_ENABLED 1
  def_skills="${cur_skills:-$HOME/.agents/skills}"
  mkdir -p "$def_skills" 2>/dev/null || true
  set_env SKILLS_DIR "$def_skills"

  if [ -z "$(get_env DESKTOP_DIR)" ] && [ -d "$HOME/Desktop" ]; then
    set_env DESKTOP_DIR "$HOME/Desktop"
  fi
  if [ -z "$(get_env DOWNLOADS_DIR)" ] && [ -d "$HOME/Downloads" ]; then
    set_env DOWNLOADS_DIR "$HOME/Downloads"
  fi

  def_code="${cur_code:-$HOME/code}"
  ask_dir CODE_DIR "宿主机代码工作目录（容器内挂载为 /workspace/code，供 Claude 与 hostrun 直接读写编译）" \
          "$def_code" yes "$force" no

  echo "  ✓ 共享目录映射已就绪："
  echo "    /skills              ⇔ $(get_env SKILLS_DIR)"
  [ -n "$(get_env DESKTOP_DIR)" ]   && echo "    /workspace/Desktop   ⇔ $(get_env DESKTOP_DIR)"
  [ -n "$(get_env DOWNLOADS_DIR)" ] && echo "    /workspace/Downloads ⇔ $(get_env DOWNLOADS_DIR)"
  [ -n "$(get_env CODE_DIR)" ]      && echo "    /workspace/code      ⇔ $(get_env CODE_DIR)"
  return 0
}

setup_dirs() {
  local force="${1:-}" hr_cur warn_data="yes" d def_skills def_code
  if [ "${AUTO_DEPLOY:-0}" = "1" ]; then
    [ -n "$(get_env DATA_DIR)" ] || set_env DATA_DIR ""
    if [ "${AUTO_ISOLATION:-0}" = "1" ] || [ "$(get_env HOSTRUN_ENABLED)" = "0" ]; then
      set_env HOSTRUN_ENABLED 0
      set_env SKILLS_DIR ""
      set_env DESKTOP_DIR ""
      set_env DOWNLOADS_DIR ""
      set_env CODE_DIR ""
      echo "  ✓ 自动配置：纯隔离模式（HOSTRUN_ENABLED=0）"
    else
      set_env HOSTRUN_ENABLED 1
      def_skills="$(get_env SKILLS_DIR)"; def_skills="${def_skills:-$HOME/.agents/skills}"
      mkdir -p "$def_skills" 2>/dev/null || true
      set_env SKILLS_DIR "$def_skills"
      [ -z "$(get_env DESKTOP_DIR)" ]   && [ -d "$HOME/Desktop" ]   && set_env DESKTOP_DIR "$HOME/Desktop"
      [ -z "$(get_env DOWNLOADS_DIR)" ] && [ -d "$HOME/Downloads" ] && set_env DOWNLOADS_DIR "$HOME/Downloads"
      def_code="$(get_env CODE_DIR)"; def_code="${def_code:-$HOME/code}"
      mkdir -p "$def_code" 2>/dev/null || true
      set_env CODE_DIR "$def_code"
      echo "  ✓ 自动配置共享目录：/skills ⇔ $def_skills | /workspace/code ⇔ $def_code"
    fi
    return 0
  fi
  hr_cur="$(get_env HOSTRUN_ENABLED)"
  [ "${hr_cur:-1}" = "1" ] && warn_data="no"
  ask_dir DATA_DIR "用户数据目录（Chrome 资料、Claude 登录状态，建议直接回车放 Docker 内部存储）" \
          "-" yes "$force" "$warn_data"
  d="$(get_env DATA_DIR)"
  if [ -n "$d" ]; then chmod 700 "$d"; fi   # 只允许当前用户访问
  setup_hostrun_dirs "$force"
  return 0
}
