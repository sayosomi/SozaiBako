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
app=.build/SozaiBako.app
mkdir -p .build
tmp=$(mktemp -d .build/package.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
cat > "$tmp/expected" <<'FILES'
./Contents
./Contents/Info.plist
./Contents/MacOS
./Contents/MacOS/SozaiBako
./Contents/_CodeSignature
./Contents/_CodeSignature/CodeResources
FILES

check_bundle() {
    [[ -d "$1" && ! -L "$1" ]] || return 1
    (cd "$1" && find . -mindepth 1 | LC_ALL=C sort) > "$tmp/actual" || return 1
    cmp -s "$tmp/expected" "$tmp/actual" || return 1
    [[ -z "$(find "$1" ! -type f ! -type d -print)" ]] || return 1
    codesign --verify --deep --strict "$1"
}

# 以前のビルドに別のファイルがあれば、書き換えずに止める。
if [[ -e "$app" || -L "$app" ]]; then
    check_bundle "$app" || { echo "既存の $app を確認し、別の場所へ移動してください。" >&2; exit 1; }
fi
swift build -c "$configuration" --product SozaiCho
binary=$(swift build -c "$configuration" --show-bin-path)/SozaiCho
target="$tmp/SozaiBako.app"
mkdir -p "$target/Contents/MacOS"
install -m 755 "$binary" "$target/Contents/MacOS/SozaiBako"
cat > "$target/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>SozaiBako</string>
<key>CFBundleDisplayName</key><string>SozaiBako</string>
<key>CFBundleIdentifier</key><string>local.sozaicho.app</string>
<key>CFBundleExecutable</key><string>SozaiBako</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>ja</string>
<key>CFBundleLocalizations</key><array><string>ja</string></array>
<key>CFBundleVersion</key><string>10</string>
<key>CFBundleShortVersionString</key><string>1.3.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Swift のリンク時に残るソースと中間生成物への参照を署名前に取り除く。
if [[ "$configuration" == release ]]; then strip -S "$target/Contents/MacOS/SozaiBako"; fi
codesign --force -s - "$target"
check_bundle "$target"
if [[ "$configuration" == release ]]; then
    version=$(plutil -extract CFBundleShortVersionString raw "$target/Contents/Info.plist")
    name="SozaiBako-v${version%.0}.zip"
    if LC_ALL=C grep -aFq -e "$PWD/" -e "$HOME/" "$target/Contents/MacOS/SozaiBako"; then
        echo '実行ファイルにビルド環境のパスが残っています。' >&2
        exit 1
    fi
    ditto -c -k --keepParent --norsrc --noextattr "$target" "$tmp/$name"
    ditto -x -k "$tmp/$name" "$tmp/unpacked"
    check_bundle "$tmp/unpacked/SozaiBako.app"
    diff -r "$target" "$tmp/unpacked/SozaiBako.app"
    if [[ -L ".build/$name" || -d ".build/$name" ]]; then exit 1; fi
    mv -f "$tmp/$name" ".build/$name"
    echo ".build/$name"
fi
if [[ -d "$app" ]]; then mv "$app" "$tmp/previous.app"; fi
if ! mv "$target" "$app"; then
    if [[ -d "$tmp/previous.app" ]]; then mv "$tmp/previous.app" "$app"; fi
    exit 1
fi
echo "$app"
