#!/bin/bash
# 生成先を再利用すると既存のテスト作品に影響するので、新規フォルダに限る。
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
out=${1:?"新規フォルダのパスを指定してください"}
command -v ffmpeg >/dev/null
mkdir -- "$out"
out=$(cd "$out" && pwd)
app="$out/SozaiProbe.app"
mkdir -p "$app/Contents/MacOS" "$out/Samples"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>SozaiProbe</string>
  <key>CFBundleIdentifier</key><string>local.sozaicho.dragprobe</string>
  <key>CFBundleName</key><string>SozaiProbe</string>
  <key>CFBundleDisplayName</key><string>素材帖 テスト</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
swiftc -swift-version 5 -warnings-as-errors "$src/main.swift" -o "$app/Contents/MacOS/SozaiProbe"
codesign -s - --force "$app"
cd "$out/Samples"
ffmpeg -nostdin -v error -n -f lavfi -i 'gradients=s=1280x720:c0=0xc4a7e7:c1=0x31748f:x0=0:y0=0:x1=1280:y1=720' \
    -vf 'drawbox=x=500:y=220:w=280:h=280:color=0xf6c177:t=fill' -frames:v 1 -update 1 'A Still.png'
ffmpeg -nostdin -v error -n -f lavfi -i 'anoisesrc=d=2:c=pink:a=0.08:r=48000:s=1' \
    -af 'afade=in:d=0.3,afade=out:st=1:d=1' -c:a pcm_s16le 'B Noise.wav'
ffmpeg -nostdin -v error -n -f lavfi -i 'testsrc2=s=1280x720:r=24:d=3' \
    -an -c:v prores_ks -profile:v 0 -pix_fmt yuv422p10le 'C Motion.mov'
"$app/Contents/MacOS/SozaiProbe" --test
