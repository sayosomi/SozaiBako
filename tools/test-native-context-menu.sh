#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -ne 1 ]]; then
    echo 'Usage: tools/test-native-context-menu.sh <scratch-path used by tools/test.sh>' >&2
    exit 2
fi
scratch="$1"
products="$scratch/out/Products/Debug"
if [[ -f "$products/SozaiCore.o" ]]; then
    module_dir="$products"
    objects=("$products/SozaiCore.o")
else
    # Classic SwiftPM layout (before the Xcode-backed build engine).
    products="$(swift build --scratch-path "$scratch" --show-bin-path)"
    module_dir="$products/Modules"
    shopt -s nullglob
    objects=("$products"/SozaiCore.build/*.swift.o)
fi
if [[ ${#objects[@]} -eq 0 || ! -d "$module_dir" ]]; then
    echo 'Run tools/test.sh with the same scratch path first.' >&2
    exit 1
fi
swiftc -parse-as-library -I "$module_dir" Sources/SozaiCho/NativeFileMenu.swift Sources/SozaiCho/DragSource.swift Sources/SozaiCho/PostingFields.swift Sources/SozaiCho/TagInput.swift Sources/SozaiCho/RegistrationSession.swift Sources/SozaiCho/Appearance.swift Sources/SozaiCho/RegisteredDetailFields.swift \
    Tests/NativeContextMenu/main.swift "${objects[@]}" -lsqlite3 -o "$scratch/native-context-menu-check"
"$scratch/native-context-menu-check"
