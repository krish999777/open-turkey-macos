#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_BUNDLE="$ROOT_DIR/FocusShield.app"
MACOS_DIR="$APP_BUNDLE/Contents/MacOS"
RES_DIR="$APP_BUNDLE/Contents/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
fi

echo "Compiling focusshield-helper..."
swiftc -O \
  -parse-as-library \
  -framework Foundation \
  -framework CryptoKit \
  "$ROOT_DIR/Sources/SharedModels.swift" \
  "$ROOT_DIR/Sources/HelperDaemon.swift" \
  -o "$MACOS_DIR/focusshield-helper"

echo "Compiling FocusShield GUI app..."
swiftc -O \
  -framework AppKit \
  -framework SwiftUI \
  -framework CryptoKit \
  -framework ServiceManagement \
  -framework UniformTypeIdentifiers \
  "$ROOT_DIR/Sources/SharedModels.swift" \
  "$ROOT_DIR/Sources/AppBlocker.swift" \
  "$ROOT_DIR/Sources/ProxyServer.swift" \
  "$ROOT_DIR/Sources/HelperManager.swift" \
  "$ROOT_DIR/Sources/BlockedPopupPanel.swift" \
  "$ROOT_DIR/Sources/FocusManager.swift" \
  "$ROOT_DIR/Sources/ContentView.swift" \
  "$ROOT_DIR/Sources/main.swift" \
  -o "$MACOS_DIR/FocusShield"

codesign --force --deep --sign - "$APP_BUNDLE"
echo "Built: $APP_BUNDLE"
