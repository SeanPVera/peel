#!/bin/zsh
set -euo pipefail

GUI_BIN="$1"
PEEL_SWIFT="$2"
INFO_PLIST="$3"
ICON_SCRIPT="$4"
APP_DIR="$5"
GENERATED_SWIFT="$6"
WORK_DIR="$7"

MODULE_CACHE="$WORK_DIR/ModuleCache"
mkdir -p "$MODULE_CACHE"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

# 1. Copy compiled GUI executable
cp "$GUI_BIN" "$APP_DIR/Contents/MacOS/Peel"
chmod +x "$APP_DIR/Contents/MacOS/Peel"

# 2. Compile peel.swift into Contents/Resources/peel (CLI contract)
/usr/bin/swiftc -O -module-cache-path "$MODULE_CACHE" "$PEEL_SWIFT" -o "$APP_DIR/Contents/Resources/peel"
chmod +x "$APP_DIR/Contents/Resources/peel"

# 3. Copy Info.plist and write PkgInfo
cp "$INFO_PLIST" "$APP_DIR/Contents/Info.plist"
printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"

# 4. Generate AppIcon.icns
ICON_GEN_BIN="$WORK_DIR/generate-icon"
if [[ ! -x "$ICON_GEN_BIN" || "$ICON_SCRIPT" -nt "$ICON_GEN_BIN" ]]; then
    /usr/bin/swiftc -O -module-cache-path "$MODULE_CACHE" "$ICON_SCRIPT" -o "$ICON_GEN_BIN"
fi
"$ICON_GEN_BIN" "$APP_DIR/Contents/Resources/AppIcon.icns" "$WORK_DIR"

# 5. Ad-hoc sign nested CLI binary then app bundle (no special entitlements)
/usr/bin/codesign --force -s - "$APP_DIR/Contents/Resources/peel" >/dev/null 2>&1 || true
/usr/bin/codesign --force -s - "$APP_DIR" >/dev/null 2>&1 || true

# 6. Emit generated Swift file exposing assembled bundle path to test/helper targets
if [[ -n "${GENERATED_SWIFT:-}" ]]; then
    cat > "$GENERATED_SWIFT" <<EOF
import Foundation

public enum BundledApp {
    public static let appURL = URL(fileURLWithPath: "$APP_DIR")
    public static var embeddedPeelURL: URL {
        appURL.appendingPathComponent("Contents/Resources/peel")
    }
}
EOF
fi
