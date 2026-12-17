#!/bin/bash
# Spike 83a: put the widget extension into a built ClaudeUsage app and sign both.
#   spike/widget/bundle.sh <path/to/ClaudeUsage Dev.app>
set -euo pipefail
APP="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")"
APP_ID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
TEAM=$(security find-certificate -c "$IDENTITY" -p | openssl x509 -noout -subject | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p')
[ -n "$TEAM" ] || { echo "✗ no team id"; exit 1; }
GROUP="$TEAM.$APP_ID"
EXT="$APP/Contents/PlugIns/UsageMeterWidget.appex"
TMP=$(mktemp -d)

if [ -n "${EXT_SRC:-}" ]; then
  # Prebuilt extension (e.g. by xcodebuild): take its binary and Resources (App Intents metadata).
  rm -rf "$EXT"; mkdir -p "$EXT/Contents/MacOS"
  cp "$EXT_SRC/Contents/MacOS/UsageMeterWidget" "$EXT/Contents/MacOS/"
  [ -d "$EXT_SRC/Contents/Resources" ] && cp -R "$EXT_SRC/Contents/Resources" "$EXT/Contents/"
else
for a in arm64 x86_64; do
  # Same as Xcode for an app extension: extension-safe API only and the extension entry point
  # (without -e _NSExtensionMain the process traps in ExtensionFoundation at launch).
  swiftc -O -parse-as-library -application-extension -target $a-apple-macos11.0 -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
    -framework WidgetKit -framework SwiftUI -Xlinker -e -Xlinker _NSExtensionMain Widget.swift -o "$TMP/w-$a"
done
rm -rf "$EXT"; mkdir -p "$EXT/Contents/MacOS"
lipo -create "$TMP/w-arm64" "$TMP/w-x86_64" -output "$EXT/Contents/MacOS/UsageMeterWidget"
fi
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")
cat > "$EXT/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$APP_ID.widget</string>
    <key>CFBundleName</key><string>UsageMeterWidget</string>
    <key>CFBundleDisplayName</key><string>Usage Meter</string>
    <key>CFBundleExecutable</key><string>UsageMeterWidget</string>
    <key>CFBundlePackageType</key><string>XPC!</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>LSMinimumSystemVersion</key><string>11.0</string>
    <key>UMAppGroup</key><string>$GROUP</string>
    <key>NSExtension</key><dict>
        <key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string>
    </dict>
</dict>
</plist>
PL
cat > "$TMP/ext.entitlements" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>com.apple.security.app-sandbox</key><true/>
    <key>com.apple.security.application-groups</key><array><string>$GROUP</string></array>
</dict></plist>
PL
cat > "$TMP/app.entitlements" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>com.apple.security.application-groups</key><array><string>$GROUP</string></array>
</dict></plist>
PL
TS="${TIMESTAMP:---timestamp=none}"
/usr/libexec/PlistBuddy -c "Delete :UMAppGroup" "$APP/Contents/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :UMAppGroup string $GROUP" "$APP/Contents/Info.plist"
codesign --force --options runtime $TS --entitlements "$TMP/ext.entitlements" --sign "$IDENTITY" "$EXT"
codesign --force --options runtime $TS --entitlements "$TMP/app.entitlements" --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep "$APP"
echo "✓ $EXT  group=$GROUP"
