#!/bin/bash
# rapidmlx-menubar / rapidmlx-ctl — 一条命令安装: 编译 → 部署 runtime → 装 LaunchAgent
# runtime 与 rapidmlx venv 平行: ~/venv/rapidmlx-ctl/ (开发与运行隔离, 不放共享卷)
set -e
cd "$(dirname "$0")"

HOME_DIR="$HOME"
RUNTIME_DIR="$HOME_DIR/venv/rapidmlx-ctl"
LABEL="com.rapidmlx.menubar"
PLIST_NAME="com.rapidmlx.menubar.plist"

echo "[1/4] 编译 ..."
swiftc -O -framework AppKit -o rapidmlx-ctl rapidmlx-ctl.swift

echo "[2/4] 部署 runtime 配置 (与 rapidmlx venv 平行) ..."
mkdir -p "$RUNTIME_DIR"
cp rapidmlx-ctl "$RUNTIME_DIR/rapidmlx-ctl"
# server-config.plist 模板: __HOME__ → 实际家目录
sed "s|__HOME__|$HOME_DIR|g" server-config.plist > "$RUNTIME_DIR/server-config.plist"
echo "     配置文件: $RUNTIME_DIR/server-config.plist (改参数后重启 bar 生效)"

echo "[3/4] 安装 LaunchAgent ..."
# plist 模板: __HOME__ → 实际家目录
sed "s|__HOME__|$HOME_DIR|g" com.rapidmlx.menubar.plist > "$HOME/Library/LaunchAgents/$PLIST_NAME"
# 残留 job 会导致 bootstrap I/O error: 先 bootout, 确认卸载后再 bootstrap
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
sleep 1
if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
    echo "  旧 job 残留, 强制 bootout ..."
    launchctl bootout "gui/$(id -u)/$LABEL" 2>&1 || true
    sleep 1
fi
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/$PLIST_NAME"

echo "[4/4] 完成. 菜单栏应出现: RapidMLX： ▶️ ⏸️ ⏏️ 🟢"
echo "     server 由 bar 直接看护, 不需要 server 的 LaunchAgent plist"
echo "     server 参数: $RUNTIME_DIR/server-config.plist"
