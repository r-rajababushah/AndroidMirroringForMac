#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="Android Mirroring"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_PATH="$DIST_DIR/Android-Mirroring-v1.0.0-macOS-x86_64.dmg"
DMG_STAGE="$DIST_DIR/dmg-stage"
SCRCPY_DIR="$ROOT_DIR/Vendor/scrcpy/macos-x86_64"
COMPANION_APK="$ROOT_DIR/AndroidCompanion/build/out/AndroidCompanion.apk"

export TMPDIR=/tmp
export CLANG_MODULE_CACHE_PATH=/tmp/clang-cache

if [[ ! -f "$SCRCPY_DIR/scrcpy-server" || ! -x "$SCRCPY_DIR/adb" ]]; then
    echo "Pinned scrcpy v5.0.1 assets missing; running setup_dependencies.sh..."
    "$ROOT_DIR/Scripts/setup_dependencies.sh"
fi

if [[ ! -f "$COMPANION_APK" ]]; then
    echo "Building AndroidCompanion.apk..."
    "$ROOT_DIR/Scripts/build_companion.sh"
fi

echo "[1/6] Building native x86_64 Release binary..."
/usr/bin/swift build \
    --disable-sandbox \
    --configuration release \
    --arch x86_64 \
    --scratch-path "$ROOT_DIR/.build" \
    --cache-path "$ROOT_DIR/.build/cache" \
    --config-path "$ROOT_DIR/.build/config" \
    --security-path "$ROOT_DIR/.build/security"

RELEASE_BIN_DIR="$ROOT_DIR/.build/x86_64-apple-macosx/release"
EXECUTABLE_PATH="$RELEASE_BIN_DIR/AndroidMirroringApp"

if [[ ! -x "$EXECUTABLE_PATH" ]]; then
    echo "Release executable not found at $EXECUTABLE_PATH" >&2
    exit 1
fi

echo "[2/6] Generating AppIcon.icns..."
mkdir -p "$DIST_DIR"
rm -rf "$APP_BUNDLE" "$DMG_STAGE" "$DMG_PATH"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources/LICENSES"
/usr/bin/swift "$ROOT_DIR/Scripts/generate_icon.swift" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

echo "[3/6] Assembling $APP_NAME.app bundle..."
cp "$EXECUTABLE_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Copy SwiftPM resource bundle if generated
if [[ -d "$RELEASE_BIN_DIR/AndroidMirroring_AndroidMirroringApp.bundle" ]]; then
    cp -R "$RELEASE_BIN_DIR/AndroidMirroring_AndroidMirroringApp.bundle" "$APP_BUNDLE/Contents/Resources/"
fi

# Bundle verified scrcpy v5.0.1 server, ADB, fallback scrcpy binary, Companion APK, and licenses
cp "$SCRCPY_DIR/scrcpy-server" "$APP_BUNDLE/Contents/Resources/scrcpy-server"
cp "$SCRCPY_DIR/adb" "$APP_BUNDLE/Contents/Resources/adb"
cp "$SCRCPY_DIR/scrcpy" "$APP_BUNDLE/Contents/Resources/scrcpy"
chmod +x "$APP_BUNDLE/Contents/Resources/adb" "$APP_BUNDLE/Contents/Resources/scrcpy"
cp "$COMPANION_APK" "$APP_BUNDLE/Contents/Resources/AndroidCompanion.apk"
cp "$SCRCPY_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSES/scrcpy-LICENSE.txt"
if [[ -f "$ROOT_DIR/Documentation/THIRD_PARTY_LICENSES.md" ]]; then
    cp "$ROOT_DIR/Documentation/THIRD_PARTY_LICENSES.md" "$APP_BUNDLE/Contents/Resources/LICENSES/THIRD_PARTY_LICENSES.md"
fi

cat > "$APP_BUNDLE/Contents/PkgInfo" <<'EOF'
APPL????
EOF

cat > "$APP_BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Android Mirroring</string>
    <key>CFBundleExecutable</key>
    <string>Android Mirroring</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.rajababushah.AndroidMirroring</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Android Mirroring</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Android Mirroring discovers and connects to your Android phone over local Wi-Fi Wireless Debugging.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_adb-tls-connect._tcp</string>
        <string>_adb-tls-pairing._tcp</string>
        <string>_adb._tcp</string>
    </array>
</dict>
</plist>
EOF

echo "[4/6] Ad-hoc signing nested binaries and .app bundle..."
codesign --force --sign - "$APP_BUNDLE/Contents/Resources/adb"
codesign --force --sign - "$APP_BUNDLE/Contents/Resources/scrcpy"
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "[5/6] Staging DMG directory..."
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"

if [[ "${1:-}" == "--app-only" ]]; then
    echo "App bundle built, signed, and staged at $DMG_STAGE (--app-only)"
    exit 0
fi

echo "[5b/6] Creating Intel macOS .dmg installer..."
hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"
rm -rf "$DMG_STAGE"

echo "[6/6] Verifying output artifacts..."
file "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
hdiutil verify "$DMG_PATH"
ls -lh "$DMG_PATH"
du -sh "$APP_BUNDLE"
