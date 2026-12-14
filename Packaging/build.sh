#!/bin/bash
set -euo pipefail
cd "$1"
gui="$2"
work="$3"
# File providers can add FinderInfo to .app directories while codesign is running.
stage="$work/peel.nosync"
contents="$stage/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$work/modules"
export MACOSX_DEPLOYMENT_TARGET=13.0
export CLANG_MODULE_CACHE_PATH="$work/modules"
export SWIFT_MODULECACHE_PATH="$work/modules"
export SDKROOT="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
/usr/bin/swiftc -O peel.swift -o "$contents/Resources/peel"
/usr/bin/install -m 755 "$gui" "$contents/MacOS/PeelDesktop"
"$contents/Resources/peel" formats > "$work/formats.txt"
/usr/bin/swift Packaging/prepare.swift "$contents" "$work"
/usr/bin/codesign --force --sign - "$contents/Resources/peel"
/usr/bin/codesign --force --sign - "$stage"
/usr/bin/codesign --verify --deep --strict "$stage"
mkdir -p "$work/peel.app"
/bin/cp -RfX "$stage/Contents" "$work/peel.app/"
/usr/bin/codesign --verify --deep "$work/peel.app"
cat > "$work/AppPath.swift" <<'SWIFT'
import Foundation
let builtAppPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("peel.app").path
SWIFT
