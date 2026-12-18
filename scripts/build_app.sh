#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="${1:-release}"
APP_VERSION="${2:-1.0.0}"
APP_NAME="MTab"
BUNDLE_DIR="$ROOT_DIR/dist/${APP_NAME}.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$ROOT_DIR/dist/${APP_NAME}.iconset"
ICNS_PATH="$RESOURCES_DIR/AppIcon.icns"
ZIP_PATH="$ROOT_DIR/dist/${APP_NAME}-${APP_VERSION}-macOS.zip"
DMG_PATH="$ROOT_DIR/dist/${APP_NAME}-${APP_VERSION}-macOS.dmg"
DMG_STAGING="$ROOT_DIR/dist/dmg_staging"

echo "==> Building MTab ($CONFIG, v$APP_VERSION)..."
swift build -c "$CONFIG"

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/${APP_NAME}"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: built binary not found at $BIN_PATH"
  exit 1
fi

echo "==> Assembling ${APP_NAME}.app at $BUNDLE_DIR..."
rm -rf "$BUNDLE_DIR" "$ICONSET_DIR" "$ZIP_PATH" "$DMG_PATH" "$DMG_STAGING"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/${APP_NAME}"
chmod +x "$MACOS_DIR/${APP_NAME}"

echo "==> Generating AppIcon.icns..."
if [[ -f "$ROOT_DIR/assets/app_icon.png" ]]; then
  mkdir -p "$ICONSET_DIR"
  sips -z 16 16     "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
  sips -z 32 32     "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
  sips -z 32 32     "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
  sips -z 64 64     "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
  sips -z 128 128   "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
  sips -z 256 256   "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
  sips -z 512 512   "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
  sips -z 1024 1024 "$ROOT_DIR/assets/app_icon.png" --out "$ICONSET_DIR/icon_512x512@2x.png" >/dev/null
else
  swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"
fi
iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"
rm -rf "$ICONSET_DIR"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>MTab</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.mtab.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MTab</string>
    <key>CFBundleDisplayName</key>
    <string>MTab</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAccessibilityUsageDescription</key>
    <string>MTab 需要「设备控制和数据访问」（辅助功能）权限来对齐与置顶多开窗口、识别拖入操作以及通过 Control + Tab 切换标签。</string>
</dict>
</plist>
EOF

SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/ {print $2; exit}' || true)"
if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "==> Signing ${APP_NAME}.app with $SIGN_IDENTITY..."
  codesign --force --deep --sign "$SIGN_IDENTITY" "$BUNDLE_DIR"
else
  echo "==> Ad-hoc signing ${APP_NAME}.app..."
  codesign --force --deep --sign - "$BUNDLE_DIR"
fi

echo "==> Packaging ZIP ($ZIP_PATH)..."
ditto -c -k --sequesterRsrc --keepParent "$BUNDLE_DIR" "$ZIP_PATH"

echo "==> Packaging DMG ($DMG_PATH)..."
mkdir -p "$DMG_STAGING"
ditto "$BUNDLE_DIR" "$DMG_STAGING/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG_PATH" >/dev/null
rm -rf "$DMG_STAGING"

echo "==> Done!"
echo "    App: $BUNDLE_DIR"
echo "    ZIP: $ZIP_PATH"
echo "    DMG: $DMG_PATH"
