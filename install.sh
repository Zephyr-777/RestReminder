#!/bin/bash
# 编译 + 统一部署本机运行二进制、.app、Python 报告工具、LaunchAgent 并重启
set -e

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="RestReminder.app"
SUPPORT="$HOME/Library/Application Support/RestReminder"
BIN_DIR="$SUPPORT/bin"
BIN_PATH="$BIN_DIR/RestReminder"
LOGS="$HOME/Library/Logs/RestReminder"
PLIST="$HOME/Library/LaunchAgents/com.zephyr777.restreminder.plist"
WIDGET_DIR="$HOME/Documents/小组件"
UID_NUM="$(id -u)"

echo "==> 1/6 编译 RestReminder 2.0"
"$DIR/build.sh"

echo "==> 2/6 停止旧实例与 LaunchAgent"
launchctl bootout "gui/$UID_NUM/com.zephyr777.restreminder" 2>/dev/null || true
killall RestReminder 2>/dev/null || true
sleep 1

echo "==> 3/6 安装常驻二进制与视觉素材到 $SUPPORT"
mkdir -p "$BIN_DIR" "$SUPPORT/tools" "$SUPPORT/stats" "$SUPPORT/screentime" "$SUPPORT/reports" "$LOGS"
cp "$DIR/$APP_NAME/Contents/MacOS/RestReminder" "$BIN_PATH"
chmod +x "$BIN_PATH"
xattr -cr "$BIN_PATH"
codesign --force --sign - "$BIN_PATH"

if [ -f "$DIR/assets/rest-loop.mp4" ]; then
    cp "$DIR/assets/rest-loop.mp4" "$SUPPORT/rest-loop.mp4"
fi

echo "==> 4/6 更新小组件目录中的 RestReminder.app 与播报脚本"
if [ -d "$WIDGET_DIR" ]; then
    rm -rf "$WIDGET_DIR/$APP_NAME"
    cp -R "$DIR/$APP_NAME" "$WIDGET_DIR/"
    xattr -cr "$WIDGET_DIR/$APP_NAME"
    codesign --force --deep --sign - "$WIDGET_DIR/$APP_NAME"
fi
cp "$DIR/tools/"*.py "$SUPPORT/tools/"
chmod +x "$SUPPORT/tools/"*.py

echo "==> 5/6 更新并注册开机自启 LaunchAgent"
mkdir -p "$(dirname "$PLIST")"
cat > "$PLIST" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.zephyr777.restreminder</string>
    <key>ProgramArguments</key>
    <array>
        <string>$BIN_PATH</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
EOF

launchctl bootstrap "gui/$UID_NUM" "$PLIST"
sleep 3

echo "==> 6/6 验证运行状态"
if pgrep -x RestReminder >/dev/null; then
    PID="$(pgrep -x RestReminder | head -n 1)"
    echo
    echo "完成！RestReminder 2.0 已运行（PID=${PID}），图标应出现在屏幕右上角菜单栏。"
    echo "左键点击：现代 SwiftUI 仪表盘面板 · 右键点击：极速快捷菜单"
    echo "日志：$LOGS/debug.log"
    echo "数据：$SUPPORT"
else
    echo
    echo "启动失败，请检查日志：$LOGS/debug.log"
    exit 1
fi
