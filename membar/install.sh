#!/bin/bash
# rapidmlx-menubar / membar — 一条命令安装: 编译 → 部署 runtime → 装 LaunchAgent
# runtime 与 rapidmlx venv 平行: ~/venv/membar-ctl/ (开发与运行隔离, 不放共享卷)
set -e
cd "$(dirname "$0")"

HOME_DIR="$HOME"
RUNTIME_DIR="$HOME_DIR/venv/membar-ctl"
LABEL="com.rapidmlx.membar"
PLIST_NAME="com.rapidmlx.membar.plist"

echo "[1/4] 编译 ..."
swiftc -O -framework AppKit -o membar membar.swift

echo "[2/4] 部署 runtime 配置 (与 rapidmlx venv 平行) ..."
mkdir -p "$RUNTIME_DIR"
cp membar "$RUNTIME_DIR/membar"
cp membar-config.plist "$RUNTIME_DIR/membar-config.plist"
echo "     配置: $RUNTIME_DIR/membar-config.plist (改后重启 bar 生效)"

echo "[3/4] 安装 LaunchAgent ..."
sed "s|__HOME__|$HOME_DIR|g" com.rapidmlx.membar.plist > "$HOME/Library/LaunchAgents/$PLIST_NAME"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
sleep 1
if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
    echo "  旧 job 残留, 强制 bootout ..."
    launchctl bootout "gui/$(id -u)/$LABEL" 2>&1 || true
    sleep 1
fi
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/$PLIST_NAME"

echo "[4/4] 完成. 菜单栏应出现: 内存：🟢压力 xx% swap x.xG"
echo "     配置: $RUNTIME_DIR/membar-config.plist"
