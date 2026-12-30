#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -ne 1 ]]; then
    echo 'Usage: tools/test-native-details.sh <scratch-path used by tools/test.sh>' >&2
    exit 2
fi
scratch="$1"
products="$scratch/out/Products/Debug"
if [[ -f "$products/SozaiCore.o" ]]; then
    module_dir="$products"
    objects=("$products/SozaiCore.o")
else
    products="$(swift build --scratch-path "$scratch" --show-bin-path)"
    module_dir="$products/Modules"
    shopt -s nullglob
    objects=("$products"/SozaiCore.build/*.swift.o)
fi
if [[ ${#objects[@]} -eq 0 || ! -d "$module_dir" ]]; then
    echo 'Run tools/test.sh with the same scratch path first.' >&2
    exit 1
fi
# Do not link AppMain.swift: it uses the real application's standard restore location.
sources=()
for source in Sources/SozaiCho/*.swift; do
    [[ "$source" == Sources/SozaiCho/AppMain.swift ]] || sources+=("$source")
done
swiftc -swift-version 6 -parse-as-library -I "$module_dir" "${sources[@]}" \
    Tests/NativeDetails/main.swift "${objects[@]}" -lsqlite3 -o "$scratch/native-details-check"
"$scratch/native-details-check"
