#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
swiftc -swift-version 5 -O -warnings-as-errors main.swift -o "$tmp/preview"
ffmpeg -nostdin -v error -f lavfi -i 'testsrc2=s=1920x1080:r=12:d=2' \
  -start_number 0 -q:v 4 "$tmp/%02d.jpg"
ffmpeg -nostdin -v error -f lavfi -i 'anoisesrc=d=48:c=pink:a=0.08:r=48000:s=1' \
  -c:a pcm_s16le -f segment -segment_time 2 "$tmp/%02d.wav"
for run in 1 2 3; do "$tmp/preview" "$tmp"; done
