#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
rounds=${1:-100}
[[ "$rounds" =~ ^[0-9]{1,5}$ && $# -le 1 ]] || { echo 'usage: library.sh [rounds]'; exit 2; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
swift build -c release --target SozaiCore
bin=$(swift build -c release --show-bin-path)
if [[ -f "$bin/SozaiCore.o" ]]; then
    objects=("$bin/SozaiCore.o")
else
    objects=("$bin"/SozaiCore.build/*.swift.o)
fi
swiftc -O -parse-as-library -I "$bin" -I "$bin/Modules" tools/preview/LibraryRun.swift \
    "${objects[@]}" -o "$tmp/library-run"
ffmpeg -nostdin -v error -f lavfi -i 'testsrc2=s=1920x1080:r=12:d=2' \
    -frames:v 1 -q:v 4 "$tmp/sample.jpg"
ffmpeg -nostdin -v error -f lavfi -i 'anoisesrc=d=2:c=pink:a=0.08:r=48000:s=1' \
    -c:a pcm_s16le "$tmp/sample.wav"
ffmpeg -nostdin -v error -f lavfi -i 'testsrc2=s=320x180:r=24:d=2' \
    -c:v libx264 -preset ultrafast "$tmp/sample.mov"
for run in 1 2 3; do "$tmp/library-run" "$tmp" "$rounds"; done
