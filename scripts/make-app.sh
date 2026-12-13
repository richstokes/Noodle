#!/bin/bash
# Builds an unsigned dist/Noodle.app. Shared by build-app.sh (dev) and release.sh.
# Usage: scripts/make-app.sh <version> <build-number> [--universal]
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=${1:?version}
BUILD=${2:?build number}
ARCHS=()
[[ "${3:-}" == "--universal" ]] && ARCHS=(--arch arm64 --arch x86_64)

swift build -c release --product Noodle ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/Noodle"

APP="dist/Noodle.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Noodle"
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Noodle</string>
    <key>CFBundleDisplayName</key><string>Noodle</string>
    <key>CFBundleIdentifier</key><string>com.richstokes.noodle</string>
    <key>CFBundleExecutable</key><string>Noodle</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key><string>14.4</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Noodle listens to the song Spotify or Apple Music is playing to work out its key and tempo. Nothing is recorded or saved.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Noodle reads the song Spotify or Apple Music is playing so it can show its key and tempo.</string>
</dict>
</plist>
PLIST

echo "Made $APP ($VERSION, build $BUILD)"
