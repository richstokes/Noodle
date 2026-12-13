#!/bin/bash
# Builds Noodle.app in ./dist, quits any running copy and launches the new one.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --product Noodle

# Quit the running copy (if any) before replacing the bundle.
if pkill -x Noodle; then
    while pgrep -x Noodle >/dev/null; do sleep 0.2; done
fi

APP="dist/Noodle.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp .build/release/Noodle "$APP/Contents/MacOS/Noodle"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Noodle</string>
    <key>CFBundleDisplayName</key><string>Noodle</string>
    <key>CFBundleIdentifier</key><string>local.noodle</string>
    <key>CFBundleExecutable</key><string>Noodle</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.4</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Noodle listens to the song Spotify is playing to work out its key and tempo. Nothing is recorded or saved.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Noodle reads the song Spotify is playing so it can show its key and tempo.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP"
open -n "$APP"
