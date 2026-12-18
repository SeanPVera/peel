#!/bin/zsh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

CONFIG="${1:-release}"
echo "Building Peel ($CONFIG)..."
if ! swift build -c "$CONFIG" 2>/dev/null; then
    swift build --disable-sandbox -c "$CONFIG"
fi

BIN_DIR="$(swift build --disable-sandbox -c "$CONFIG" --show-bin-path)"
GUI_BIN="$BIN_DIR/Peel"

OUT_DIR="$REPO_ROOT/build"
WORK_DIR="$OUT_DIR/.work"
APP_DIR="$OUT_DIR/Peel.app"
mkdir -p "$WORK_DIR"

/bin/zsh "$REPO_ROOT/scripts/assemble-app.sh" \
    "$GUI_BIN" \
    "$REPO_ROOT/peel.swift" \
    "$REPO_ROOT/Resources/Info.plist" \
    "$REPO_ROOT/scripts/generate-icon.swift" \
    "$APP_DIR" \
    "" \
    "$WORK_DIR"

rm -rf "$WORK_DIR"

# Sign cleanly with ad-hoc identity (nested binary first, then outer bundle)
/usr/bin/codesign --force -s - "$APP_DIR/Contents/Resources/peel"
/usr/bin/codesign --force -s - "$APP_DIR"
/usr/bin/codesign --verify --deep --strict "$APP_DIR"

SIZE_KB="$(du -sk "$APP_DIR" | awk '{print $1}')"
echo "✓ Built and signed: $APP_DIR (${SIZE_KB} KB)"
