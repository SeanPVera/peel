#!/bin/bash
# Accept SwiftPM options such as --scratch-path and -c release.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build "$@"
bin=$(swift build "$@" --show-bin-path)
"$bin/smoke-test"
export PEEL_APP
PEEL_APP=$("$bin/smoke-test" --path)
flags=()
# Standalone Command Line Tools can omit this plugin directory from SwiftPM's search path.
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [[ -f "$plugins/libTestingMacros.dylib" ]]; then
    flags+=(-Xswiftc -plugin-path -Xswiftc "$plugins")
fi
swift test "$@" --disable-xctest "${flags[@]}"
