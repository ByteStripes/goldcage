#!/bin/bash
# 目录配置（被 lib-instance.sh 引入，start.command 和 config.command 用到）
# 用法：source mac/lib-dirs.sh; setup_dirs [--force]
# 第一次运行、或保存的目录在这台电脑上不存在时询问；--force 强制重新询问。
# 结果保存在 .env 的 DATA_DIR 里（共享目录 SKILLS_DIR 等请直接编辑 .env）。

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

# ask_dir <.env 键名> <说明> <默认值> <是否允许留空用 Docker 内部存储: yes/no> <是否 --force>
ask_dir() {
  local key="$1" desc="$2" def="$3" allow_empty="$4" force="$5" cur ans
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
    echo "  直接回车使用：$( [ "$keep" = "-" ] && echo "Docker 内部存储" || echo "$keep" )"
    [ "$allow_empty" = yes ] && echo "  输入 - 表示不放在真机，存在 Docker 内部存储里"
    echo "  也可以把文件夹直接拖进这个窗口"
    read -r -p "  请输入目录路径：" ans
    ans="$(clean_path "$ans")"
    [ -z "$ans" ] && ans="$keep"

    if [ "$ans" = "-" ] && [ "$allow_empty" = yes ]; then
      set_env "$key" ""; echo "  已设置：Docker 内部存储"; return 0
    fi
    if [[ "$ans" != /* ]]; then echo "  ✗ 请输入完整路径（以 / 开头）"; continue; fi
    if [[ "$ans" != /Users/* && "$ans" != /Volumes/* ]]; then
      echo "  ✗ 目录必须在 /Users 或 /Volumes（外接硬盘）下面，否则 Docker 默认无法访问"
      continue
    fi
    if [[ "$ans" == "$HOME"* || "$ans" == *"/$(id -un)/"* || "$ans" == *"/$(id -un)" ]]; then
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

setup_dirs() {
  local force="${1:-}"
  ask_dir DATA_DIR "用户数据目录（Chrome 资料、Claude 登录状态，里面有登录凭证）" \
          "-" yes "$force"
  local d; d="$(get_env DATA_DIR)"
  if [ -n "$d" ]; then chmod 700 "$d"; fi   # 只允许当前用户访问
  return 0
}
