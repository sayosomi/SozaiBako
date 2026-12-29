#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
app=$(mktemp -d .build/Probe.XXXXXXXX)/SozaiHotKey.app
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SozaiHotKey</string>
<key>CFBundleIdentifier</key><string>local.sozaicho.hotkey</string>
<key>CFBundleName</key><string>SozaiHotKey</string>
<key>CFBundleDisplayName</key><string>素材帖 キー検証</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
swiftc -swift-version 5 -warnings-as-errors main.swift -o "$app/Contents/MacOS/SozaiHotKey"
codesign -s - --force "$app"
"$app/Contents/MacOS/SozaiHotKey" --test
echo "tools/hotkey/$app"
