#!/bin/bash
# 双击停止 ClaudeBox（登录状态和设置会保留）
cd "$(dirname "$0")/.." || exit 1
docker compose stop
echo "ClaudeBox 已停止。"
