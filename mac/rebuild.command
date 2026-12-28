#!/bin/bash
# 双击：先备份数据，再用最新的 Dockerfile 重建桌面容器（改过 desktop/ 下的文件后用）。
# 登录状态、Chrome 资料、Claude Code 都在数据卷里，重建不会丢；为保险起见，重建前先把数据卷打包备份到
# ~/goldcage-backups/。新容器起不来时自动换回重建前的镜像。
#
#   rebuild.command                正式执行（桌面会重启，所有窗口关闭）；有多套实例时会让你选
#   rebuild.command --check        只检查，不停容器、不重建
#   rebuild.command [--check] work 指定实例
#   脚本修订：fyusQGFwOLTSnqdsA3wnGHzJ
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=lib-instance.sh
. mac/lib-instance.sh
set -uo pipefail
CHECK=0; NAME=""
for a in "$@"; do case "$a" in --check) CHECK=1 ;; *) NAME="$a" ;; esac; done
log() { echo "[$(date '+%H:%M:%S')] $*"; }
pause() { [ -t 0 ] && { echo "按回车关闭"; read -r; }; }
fail() { log "失败：$*"; pause; exit 1; }

docker info >/dev/null 2>&1 || fail "Docker 没有运行"
instance_pick "${NAME}"
instance_use "${PICKED}" || fail "没有这个实例：${PICKED}"
log "实例：${INSTANCE}（compose 项目 ${PROJECT}）"
sync_outlet_from_env
ensure_identity
if [ "${CHECK}" = 1 ]; then
  check_and_lock_region_ip --check-only
else
  check_and_lock_region_ip
fi
BAK_DIR="${HOME}/goldcage-backups"
VOL="$(get_env DATA_VOLUME)"; VOL="${VOL:-claudebox-home}"
IMG="$(get_env DESKTOP_IMAGE)"; IMG="${IMG:-goldcage-desktop:latest}"
PREV="${IMG%%:*}:previous"
PORT="$(get_env DESKTOP_PORT)"; PORT="${PORT:-3000}"
DATA_DIR="$(get_env DATA_DIR)"

# 改名前（ClaudeBox）的默认实例属于 compose 项目 claudebox：把它当作"当前这套"来停止、备份，重建前再移除。
LEGACY=0; legacy_running && LEGACY=1
cur() { if [ "${LEGACY}" = 1 ]; then docker compose -p claudebox --env-file "${ENV_FILE}" "$@"; else dc "$@"; fi; }
[ "${LEGACY}" = 1 ] && log "发现改名前的旧容器（项目 claudebox），会在重建时迁移到新项目 ${PROJECT}（数据卷不变）"

# 构建前先给当前容器用的镜像打上 :previous 标签，用于回滚。
# Docker 的 containerd 镜像存储里，镜像一旦失去标签就查不到了，所以必须在构建（标签被移走）之前打。
OLD_ID="$(docker inspect -f '{{.Image}}' "$(cur ps -q desktop 2>/dev/null)" 2>/dev/null || true)"
HAVE_PREV=0
if [ -n "${OLD_ID}" ]; then
  if [ "$(docker image inspect -f '{{.Id}}' "${IMG}" 2>/dev/null)" = "${OLD_ID}" ]; then
    docker tag "${IMG}" "${PREV}" && HAVE_PREV=1
  else
    docker tag "${OLD_ID}" "${PREV}" 2>/dev/null && HAVE_PREV=1
  fi
fi
if [ "${HAVE_PREV}" = 1 ]; then
  log "已把当前容器用的镜像标记为 ${PREV}，新容器起不来时用它回滚"
elif [ -n "${OLD_ID}" ]; then
  log "注意：当前容器用的镜像已经没有标签（之前单独构建过），无法保留用于回滚；数据仍会先备份"
fi

log "1/6 构建镜像（只用缓存里的层时几秒钟就好）"
dc_build_with_outlet -q desktop || fail "镜像构建失败，容器没有动"

NEW_ID="$(docker image inspect -f '{{.Id}}' "${IMG}")"
log "当前容器镜像：${OLD_ID:-（没有运行中的桌面容器）}"
log "新镜像：${NEW_ID}"
[ "$(docker run --rm --entrypoint printenv "${IMG}" GTK_IM_MODULE)" = keysync ] || fail "新镜像里没有 GTK_IM_MODULE=keysync"

if [ -z "${DATA_DIR}" ]; then
  docker volume inspect "${VOL}" >/dev/null 2>&1 || fail "找不到数据卷 ${VOL}"
  mkdir -p "${BAK_DIR}" || fail "无法创建备份目录 ${BAK_DIR}"
  avail_kb="$(df -k "${BAK_DIR}" | awk 'NR==2{print $4}')"
  [ "${avail_kb:-0}" -gt $((10 * 1024 * 1024)) ] || fail "${BAK_DIR} 所在磁盘剩余不足 10 GB"
else
  log "数据目录是本机路径 ${DATA_DIR}（不在 Docker 里），重建不会碰它，跳过打包备份"
fi

if [ "${CHECK}" = 1 ]; then
  log "检查通过（--check 模式，没有停止或重建任何东西）"
  exit 0
fi

log "2/6 停止桌面容器（网关容器不动）"
cur stop desktop || fail "停止桌面容器失败"

if [ -z "${DATA_DIR}" ]; then
  BAK="${BAK_DIR}/${VOL}-$(date +%Y%m%d-%H%M%S).tar.gz"
  log "3/6 备份数据卷 ${VOL} → ${BAK}（出现 \"socket ignored\" 是正常的：运行时套接字不需要备份）"
  if ! docker run --rm --entrypoint tar -v "${VOL}":/src:ro -v "${BAK_DIR}":/bak "${IMG}" \
        czf "/bak/$(basename "${BAK}")" -C /src . \
     || ! tar tzf "${BAK}" >/dev/null 2>&1; then
    log "备份失败，按原样启动回去，不重建"
    cur start desktop
    fail "备份失败（${BAK}），容器已按原样启动"
  fi
  log "备份完成：$(du -h "${BAK}" | cut -f1)"
else
  log "3/6 跳过打包备份（数据在本机目录 ${DATA_DIR}）"
fi

log "4/6 用新镜像重建桌面容器"
apply_dmi_override
legacy_down
dc up -d --no-build || log "docker compose up 报错，继续检查"

log "5/6 自检"
ok=0
for _ in $(seq 1 90); do
  if curl -s -o /dev/null "http://127.0.0.1:${PORT}" && \
     [ "$(dc exec -T desktop printenv GTK_IM_MODULE 2>/dev/null)" = keysync ]; then ok=1; break; fi
  sleep 2
done
if [ "$ok" = 1 ] && dc exec -T desktop test -d /config/.config; then
  log "6/6 完成：桌面已用新镜像启动，GTK_IM_MODULE=keysync，数据目录 /config 在"
  log "在浏览器里重新打开 http://127.0.0.1:${PORT} 即可"
  show_notice
  pause; exit 0
fi

log "6/6 新容器没有通过自检，换回重建前的镜像"
if [ "${HAVE_PREV}" = 1 ]; then
  docker tag "${PREV}" "${IMG}" && dc up -d --no-build
  log "已回滚到 ${PREV}。数据卷没有被改动。请根据上面的报错排查，或附上这段输出到项目 Issue 反馈"
else
  log "没有可回滚的旧镜像。数据卷没有被改动，备份在 ${BAK_DIR}。请根据上面的报错排查，或附上这段输出到项目 Issue 反馈"
fi
pause; exit 1
