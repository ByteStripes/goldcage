#!/bin/bash
# 桌面会话入口（由 Selkies 以 `bash /defaults/startwm.sh` 启动）。
# 先清掉只给容器初始化和 Selkies 用的环境变量，再交给底座原来的启动脚本（构建时改名为 startwm.base.sh）。
# 这样桌面里的程序（包括 Claude）看到的是一个普通桌面的环境，而不是容器的配置参数。
# 清理清单修订：wpfXoXZ_YRPLhypQSd1dVNzS

for v in $(compgen -e); do
  case "$v" in
    # 会话需要：Selkies 的会话总线和输入转发（LD_PRELOAD）
    SELKIES_SESSION_BUS|SELKIES_SESSION_ID) ;;
    # 容器配置、Selkies 画面参数、底座内部变量：桌面程序用不到
    SELKIES_*|BOX_*|HOST_*|TITLE|LICENSE_KEY|LSIO_*|S6_*|VIRTUAL_ENV|PUID|PGID|START_DOCKER|DISABLE_DRI3|NVIDIA_*|FAKE_UDEV_LIB)
      unset "$v" ;;
  esac
done

# PATH 里去掉底座内部用的目录
clean=""
IFS=: read -r -a parts <<<"$PATH"
for p in "${parts[@]}"; do
  case "$p" in /lsiopy/bin|/command|"") continue ;; esac
  clean="${clean:+$clean:}$p"
done
export PATH="$clean"
export XCURSOR_THEME=Adwaita
if [ "${GDK_SCALE:-2}" = "2" ]; then export XCURSOR_SIZE=48; else export XCURSOR_SIZE=24; fi

exec bash /defaults/startwm.base.sh "$@"
