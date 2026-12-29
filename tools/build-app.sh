#!/bin/bash
# ローカルで試せるアプリを .build 以下に作る。
set -euo pipefail
cd "$(dirname "$0")/.."
configuration=debug
if [[ "$#" -eq 1 && "$1" == "--release" ]]; then
    configuration=release
elif [[ "$#" -ne 0 ]]; then
    echo "Usage: tools/build-app.sh [--release]" >&2
    exit 2
fi
swift build -c "$configuration" --product SozaiCho
binary=$(swift build -c "$configuration" --show-bin-path)/SozaiCho
app=.build/素材帖.app
mkdir -p "$app/Contents/MacOS"
install -m 755 "$binary" "$app/Contents/MacOS/SozaiCho"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>素材帖</string>
<key>CFBundleIdentifier</key><string>local.sozaicho.app</string>
<key>CFBundleExecutable</key><string>SozaiCho</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>ja</string>
<key>CFBundleLocalizations</key><array><string>ja</string></array>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force -s - "$app"
codesign --verify --strict "$app"
echo "$app"
