#!/bin/bash
# 双击启动 ClaudeBox（Mac）
cd "$(dirname "$0")/.." || exit 1

# 首次克隆开源仓库时，自动从 .example 模板生成本机配置并询问上游代理端口
if [ ! -f .env ] && [ -f .env.example ]; then
  cp .env.example .env
fi
if [ ! -f proxy/sing-box.json ] && [ -f proxy/sing-box.json.example ]; then
  cp proxy/sing-box.json.example proxy/sing-box.json
  echo
  echo "【首次配置：宿主机上游代理端口】"
  echo "  容器全部流量会通过 sing-box 透明网关转发到宿主机 SOCKS5 全局代理端口。"
  read -r -p "  请输入宿主机代理端口（直接回车默认 7890）：" PROXY_PORT
  PROXY_PORT="${PROXY_PORT:-7890}"
  sed -i '' -E "s/\"server_port\": [0-9]+/\"server_port\": ${PROXY_PORT}/" proxy/sing-box.json
  sed -i '' -E "s|^PROXY_URL=.*|PROXY_URL=http://host.docker.internal:${PROXY_PORT}|" .env
  echo "  已写入上游代理端口：${PROXY_PORT}"
fi

# 确保可选挂载的默认空目录存在，避免未配置时挂载报错
mkdir -p /Users/Shared/claudebox-empty/skills /Users/Shared/claudebox-empty/Desktop /Users/Shared/claudebox-empty/Downloads /Users/Shared/claudebox-empty/code 2>/dev/null || true

# 第一次运行（或保存的目录在这台电脑上不存在）时询问目录；想修改请双击 config.command
# shellcheck source=lib-dirs.sh
source mac/lib-dirs.sh
setup_dirs
echo
echo "数据目录：$(get_env DATA_DIR | sed 's/^$/（Docker 持久化卷 claudebox-home）/')"

if ! docker info >/dev/null 2>&1; then
  echo "正在启动 Docker Desktop..."
  open -a Docker
  for _ in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 2; done
fi
docker info >/dev/null 2>&1 || { echo "Docker 没有启动成功，请手动打开 Docker Desktop 后重试"; read -r; exit 1; }

echo "检查镜像更新..."
docker compose pull --ignore-buildable -q 2>/dev/null || true
docker compose build -q || { echo "镜像构建失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈"; read -r; exit 1; }

# Docker 虚拟机里有 DMI 硬件信息时，启用伪造覆盖层
rm -f compose.override.yaml
IMG="$(grep -E '^DESKTOP_IMAGE=' .env | cut -d= -f2)"; IMG="${IMG:-claudebox-desktop:latest}"
if docker run --rm --entrypoint test "$IMG" -d /sys/devices/virtual/dmi/id 2>/dev/null; then
  cp compose.dmi.yaml compose.override.yaml
fi

# 确保持久化数据卷存在（compose.yaml 设为 external: true 防止误删）
docker volume create claudebox-home >/dev/null 2>&1 || true

docker compose up -d || { echo "启动失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈"; read -r; exit 1; }

PORT="$(grep -E '^DESKTOP_PORT=' .env | cut -d= -f2)"; PORT="${PORT:-3000}"
echo "等待桌面就绪..."
for _ in $(seq 1 60); do curl -s -o /dev/null "http://127.0.0.1:$PORT" && break; sleep 2; done
if [ -d "/Applications/Google Chrome.app" ]; then
  open -na "Google Chrome" --args "--app=http://127.0.0.1:$PORT"
else
  open "http://127.0.0.1:$PORT"
fi
echo "ClaudeBox 已启动：http://127.0.0.1:$PORT"
echo "提示：如需将 Cmd+W / Cmd+T 优先传进虚拟机，请点左侧菜单进入全屏（Ctrl+Shift+F），或在窗口模式下直接用 Ctrl+W。"
