#!/bin/bash
set -e

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="RestReminder.app"
APP_DIR="$DIR/$APP_NAME"
MACOS_DIR="$APP_DIR/Contents/MacOS"
RESOURCES_DIR="$APP_DIR/Contents/Resources"
CACHE_DIR="$DIR/cache"

echo "==> Building $APP_NAME (v2.0.0)..."

mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"
mkdir -p "$CACHE_DIR"

cp "$DIR/Info.plist" "$APP_DIR/Contents/Info.plist"

swiftc -O \
    -module-cache-path "$CACHE_DIR" \
    -target arm64-apple-macosx13.0 \
    -framework Cocoa \
    -framework SwiftUI \
    -framework Metal \
    -framework QuartzCore \
    -framework IOKit \
    -framework AVFoundation \
    -framework CoreMediaIO \
    -framework CoreAudio \
    -o "$MACOS_DIR/RestReminder" \
    "$DIR/Sources/"*.swift

if [ -f "$DIR/assets/rest-loop.mp4" ]; then
    cp "$DIR/assets/rest-loop.mp4" "$RESOURCES_DIR/rest-loop.mp4"
    echo "==> 已打包回退循环影片 rest-loop.mp4 ($(du -h "$DIR/assets/rest-loop.mp4" | cut -f1))"
else
    rm -f "$RESOURCES_DIR/rest-loop.mp4"
    echo "==> 未找到 assets/rest-loop.mp4 —— 将仅使用 4K Metal 实时呼吸引擎 / 真熄屏"
fi

echo "==> Signing $APP_NAME..."
xattr -cr "$APP_DIR"
codesign --force --deep --sign - "$APP_DIR"

echo "==> Build complete: $APP_DIR"
