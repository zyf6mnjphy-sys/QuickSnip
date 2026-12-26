#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/QuickSnip.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
INSTALL_PATH="/Applications/QuickSnip.app"

echo "==> Cleaning build directory..."
rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "==> Generating AppIcon.icns..."
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
swift "$ROOT_DIR/Resources/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "==> Copying Info.plist..."
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "==> Compiling Swift sources..."
swiftc \
    -swift-version 5 \
    -O \
    -target arm64-apple-macosx14.0 \
    -framework AppKit \
    -framework SwiftUI \
    -framework Carbon \
    -framework CoreGraphics \
    -framework CoreImage \
    -framework ScreenCaptureKit \
    -framework ServiceManagement \
    -framework UniformTypeIdentifiers \
    "$ROOT_DIR"/Sources/*.swift \
    -o "$MACOS_DIR/QuickSnip"

bash "$ROOT_DIR/sign-mac-app.sh" "$APP_BUNDLE" "$INSTALL_PATH"

echo "==> Syncing to $INSTALL_PATH..."
stage="$(mktemp -d "/Applications/.QuickSnip.XXXXXXXX")"
cleanup() {
    local result=$?
    if [[ "$result" != 0 && -d "$stage/Previous.app" ]]; then
        if [[ -e "$INSTALL_PATH" ]]; then
            mv "$INSTALL_PATH" "$stage/Failed.app" || return
        fi
        mv "$stage/Previous.app" "$INSTALL_PATH" || return
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
ditto "$APP_BUNDLE" "$stage/QuickSnip.app"
codesign --verify --deep --strict "$stage/QuickSnip.app"
pkill -x QuickSnip 2>/dev/null || true
sleep 0.3
if [[ -d "$INSTALL_PATH" ]]; then mv "$INSTALL_PATH" "$stage/Previous.app"; fi
mv "$stage/QuickSnip.app" "$INSTALL_PATH"
codesign --verify --deep --strict "$INSTALL_PATH"

echo "==> Launching $INSTALL_PATH..."
open "$INSTALL_PATH"

echo "==> Build & install succeeded: $INSTALL_PATH"
