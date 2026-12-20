#!/bin/bash
# Builds the app as a .app and fails loudly if anything goes wrong.
#
#   ./scripts/build-swift.sh          → dist-swift/ClaudeUsage Dev.app
#                                       (bundle id com.jos.claude-usage.dev; runs
#                                       next to the regular app, own settings and log)
#   ./scripts/build-swift.sh --release → dist-swift/ClaudeUsage.app
#                                       (bundle id com.jos.claude-usage)
#   VERSION=2.1 OUT_DIR=/tmp/x ./scripts/build-swift.sh
#                                     → other version/folder, e.g. for an update test
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-3.7.1}"
OUT_DIR="${OUT_DIR:-dist-swift}"
MODE=dev
[ "${1:-}" = "--release" ] && MODE=release

if [ "$MODE" = dev ]; then
    NAME="ClaudeUsage Dev"; BUNDLE_ID="com.jos.claude-usage.dev"; DISPLAY="Usage Meter Dev"
    SCHEME="claudeusage-dev"; WIDGET_DISPLAY="Usage Meter β"
else
    NAME="ClaudeUsage"; BUNDLE_ID="com.jos.claude-usage"; DISPLAY="Usage Meter"
    SCHEME="claudeusage"; WIDGET_DISPLAY="Usage Meter"
fi
# NAME = the .app file and stays (the updater expects ClaudeUsage.app in the DMG);
# DISPLAY = what users see: menu bar tooltip, notifications, Finder (taak 57b).
FINAL="$OUT_DIR/$NAME.app"
# Built beside the old app and swapped at the end: while an app is gone (a build takes a
# minute) macOS removes its widgets from the desktop.
STAGE="$OUT_DIR/.stage"
APP="$STAGE/$NAME.app"
BUILD=$(date +%Y%m%d.%H%M%S)

fail() { echo "✗ $*" >&2; exit 1; }

echo "🧪 Swift tests..."
(cd swift && swift test -q 2>&1 | tail -5) || fail "Swift tests failed — not built"

echo "📦 Building $NAME.app..."
# Universal (Apple Silicon + Intel): an update is one-way, Intel Macs must keep working.
ARCHS=(--arch arm64 --arch x86_64)
(cd swift && swift build -c release "${ARCHS[@]}" -q) || fail "swift build failed"
BIN="$(cd swift && swift build -c release "${ARCHS[@]}" --show-bin-path)/ClaudeUsage"
[ -x "$BIN" ] || fail "$BIN missing after build"

rm -rf "$STAGE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ClaudeUsage"
cp dev/dashboard.html swift/Resources/strings.json swift/Resources/fetch.js icon/ClaudeUsage.icns "$APP/Contents/Resources/"
# Finder and Spotlight show the display name instead of the file name only through a
# localized name, and only when the base CFBundleDisplayName in Info.plist equals the
# file name (otherwise Launch Services treats it as a user rename and shows the file name).
for lang in en nl; do
    mkdir -p "$APP/Contents/Resources/$lang.lproj"
    printf '"CFBundleDisplayName" = "%s";\n"CFBundleName" = "%s";\n' "$DISPLAY" "$DISPLAY" \
        > "$APP/Contents/Resources/$lang.lproj/InfoPlist.strings"
done

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$DISPLAY</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>LSHasLocalizedDisplayName</key><true/>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>ClaudeUsage</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>CFBundleIconFile</key><string>ClaudeUsage</string>
    <key>LSMinimumSystemVersion</key><string>11.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleURLTypes</key><array><dict>
        <key>CFBundleURLName</key><string>$BUNDLE_ID</string>
        <key>CFBundleURLSchemes</key><array><string>$SCHEME</string></array>
    </dict></array>
</dict>
</plist>
EOF

# Widget extension (taak 83): built by xcodebuild from swift/Widget/project.yml (Xcode
# makes the App Intents metadata its buttons need), extension minimum macOS 12. The
# App Group is "<team id>.<bundle id>", team id from the certificate (not in the repo).
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
build_widget() {
    command -v xcodegen >/dev/null || fail "xcodegen missing (brew install xcodegen) — needed for the widget"
    local team group w=swift/Widget
    team=$(security find-certificate -c "$IDENTITY" -p | openssl x509 -noout -subject \
        | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p')
    [ -n "$team" ] || fail "no team id in the '$IDENTITY' certificate"
    group="$team.$BUNDLE_ID"
    echo "🧩 Building widget extension..."
    rm -rf "$w/build/Resources"; mkdir -p "$w/build/Resources"
    cp swift/Resources/strings.json "$w/build/Resources/"
    # Gallery and "Edit Widget" texts: Localizable.strings per language, from strings.json
    /usr/bin/python3 - "$w/build/Resources" <<'PY' || fail "widget strings failed"
import json, os, sys
out = sys.argv[1]
d = json.load(open("swift/Resources/strings.json"))
keys = lambda t: {k: v for k, v in t.items() if k.startswith("widget_") or k in ("btn_refresh", "trends_view")}
for lang, table in d["strings"].items():
    os.makedirs(f"{out}/{lang}.lproj", exist_ok=True)
    with open(f"{out}/{lang}.lproj/Localizable.strings", "w") as f:
        for k, v in sorted(keys(table).items()):
            f.write('"%s" = "%s";\n' % (k, v.replace("\\", "\\\\").replace('"', '\\"')))
PY
    (cd "$w" && xcodegen generate --quiet) || fail "xcodegen failed"
    xcodebuild -project "$w/UsageMeterWidget.xcodeproj" -scheme UsageMeterWidget -configuration Release \
        -derivedDataPath "$w/build/dd" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
        UM_WIDGET_ID="$BUNDLE_ID.widget" UM_VERSION="$VERSION" UM_BUILD="$BUILD" UM_DISPLAY="$WIDGET_DISPLAY" \
        UM_APP_GROUP="$group" UM_URL_SCHEME="$SCHEME" UM_APP_ID="$BUNDLE_ID" \
        -quiet build >"$TMP/xcodebuild.log" 2>&1 || { tail -30 "$TMP/xcodebuild.log" >&2; fail "widget build failed"; }
    mkdir -p "$APP/Contents/PlugIns"
    ditto "$w/build/dd/Build/Products/Release/UsageMeterWidget.appex" "$APP/Contents/PlugIns/UsageMeterWidget.appex"
    [ "$(lipo -archs "$APP/Contents/PlugIns/UsageMeterWidget.appex/Contents/MacOS/UsageMeterWidget")" = "x86_64 arm64" ] \
        || fail "widget is not universal"
    /usr/libexec/PlistBuddy -c "Add :UMAppGroup string $group" -c "Add :UMURLScheme string $SCHEME" "$APP/Contents/Info.plist"
    cat > "$TMP/widget.entitlements" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>com.apple.security.app-sandbox</key><true/>
    <key>com.apple.security.application-groups</key><array><string>$group</string></array>
</dict></plist>
PL
    cat > "$TMP/app.entitlements" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>com.apple.security.application-groups</key><array><string>$group</string></array>
</dict></plist>
PL
}

# Developer ID + hardened runtime (taak 33). The β gets the same runtime, so a
# hardened-runtime problem shows up there and not only after a release; it skips the
# timestamp (needs Apple's server and is only required for notarization).
# SIGN_IDENTITY=- forces an ad-hoc signature (e.g. on a Mac without the certificate; dev only).
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
if [ "$IDENTITY" != "-" ] && ! security find-identity -v -p codesigning | grep -q "$IDENTITY"; then
    [ "$MODE" = release ] && fail "no '$IDENTITY' certificate in the keychain — a release must be notarizable"
    echo "⚠ no '$IDENTITY' certificate — ad-hoc signature (dev only)"
    IDENTITY="-"
fi
if [ "$IDENTITY" = "-" ]; then
    [ "$MODE" = release ] && fail "a release needs the widget, so a Developer ID certificate"
    echo "⚠ ad-hoc signature: no widget (an App Group needs the team id)"
    codesign --force --sign - "$APP" || fail "codesign failed"
else
    TIMESTAMP=--timestamp=none
    [ "$MODE" = release ] && TIMESTAMP=--timestamp
    build_widget
    # Extension first (sandbox + App Group), then the app (App Group); never --deep.
    codesign --force --options runtime $TIMESTAMP --entitlements "$TMP/widget.entitlements" \
        --sign "$IDENTITY" "$APP/Contents/PlugIns/UsageMeterWidget.appex" || fail "codesign widget failed"
    codesign --force --options runtime $TIMESTAMP --entitlements "$TMP/app.entitlements" \
        --sign "$IDENTITY" "$APP" || fail "codesign failed"
fi
codesign --verify --strict --deep "$APP" || fail "code signature invalid"
rm -rf "$STAGE/old"; [ -e "$FINAL" ] && mv "$FINAL" "$STAGE/old"
mv "$APP" "$FINAL" || fail "swap failed (old build: $STAGE/old)"
APP="$FINAL"; rm -rf "$STAGE"
echo "✓ $APP ($(du -sh "$APP" | cut -f1), build $BUILD)"
