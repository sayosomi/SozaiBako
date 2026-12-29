#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Command Line Tools だけの環境では Swift Testing のプラグインを明示する。
plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$plugin" ]]; then
    exec swift test -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
fi
exec swift test "$@"
