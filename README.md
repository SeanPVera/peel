# peel

**A free macOS file archiver with full Keka feature parity.** One tiny native macOS GUI (`Peel.app`, ~1 MB release) wrapping a 144 KB pure-Swift CLI engine — instead of Keka's 34.4 MB bundle.

Born from reverse-engineering Keka: Keka ships 16 compiled compression engines (`keka7z`, `kekaunar`, `kekaunrar`, `kekatar`, `kekapigz`, `kekazstd`, `kekaxz`, `kekabrotli`, ...). `peel` drives the same open-source tools — already on your system or one `brew install` away — through a single CLI and native AppKit/SwiftUI wrapper.

## Feature parity with Keka

| Keka feature | peel |
|---|---|
| Create: 7Z, ZIP, TAR, GZIP, BZIP2, XZ, LZIP, BROTLI, ZSTD, LZ4, LRZIP, DMG, ISO, WIM, TAR.GZ/BZ2/XZ/ZST | ✅ all |
| Extract: RAR, ZIPX, LZMA, EXE, CAB, WIM, MSI, MSIX/APPX, XAR, PAX, CPIO/CPGZ, CPT, JAR/WAR/AAR, IPA, APK, XPI, XIP, WPRESS, SPK, LZH, ARJ, CHM, RPM, DEB, VHD, HFS, SquashFS, ... | ✅ all, via the 7-Zip fallback engine |
| AES-256 encryption (7z) | ✅ `-p` — same AE-2 scheme, header encryption `-mhe=on` |
| Zip 2.0 legacy encryption (zip) | ✅ `-p` — same scheme |
| Split archives into volumes | ✅ `-s 100m` / `-s 1g` (native 7z/zip volumes, `split` for streams) |
| Multi-volume extraction (.001 sets, split zips) | ✅ |
| Floating drop-target window | ✅ borderless, always-able-to-front, auto-dispatches via `peel i` |
| Dock icon drag-and-drop | ✅ works even when the drop window is closed (`NSApplicationDelegate.application(_:open:)`) |
| Password prompt on encrypted extract | ✅ prompts and retries with `-p`, surfaces CLI `stderr` verbatim on failure |
| Preferences & Default App registration | ✅ default format, drop action, Trash source (`NSWorkspace.recycle`), Launch Services UTIs |
| Finder "Compress with peel" Quick Action | ✅ Automator `.workflow` in `quickaction/` |

## Prerequisites

```bash
# Engine for 7z/zipx/rar/cab/wim/iso/... + AES-256 (one time)
brew install 7zip
# Optional max-compat RAR extractor (7zz covers RAR without it)
brew install unrar
```

Core formats (`zip`, `tar`, `gzip`, `bzip2`, `dmg`, `iso`) need nothing beyond macOS itself. `brotli`/`xz`/`zstd`/`lz4`/`lrzip` use Homebrew tools when present.

## Building the macOS GUI App (`Peel.app`)

Requires macOS 13+ and Swift 6.0+ (Xcode 16+ or Command Line Tools).

```bash
# One-step release build -> build/Peel.app (ad-hoc signed, < 2 MB)
./scripts/build-app.sh

# Install to /Applications and launch
cp -R build/Peel.app /Applications/
open /Applications/Peel.app
```

### Direct `swift build` & Smoke Tests

`Package.swift` includes a SwiftPM build plugin (`AssembleAppPlugin`) that compiles `peel.swift` (`swiftc -O`) straight into `Peel.app/Contents/Resources/peel`, generates `AppIcon.icns`, and bundles `Resources/Info.plist` during `swift build`:

```bash
# Build GUI + assemble Peel.app via SwiftPM
swift build

# Sign manually with ad-hoc identity (no special entitlements needed)
codesign --force -s - build/Peel.app/Contents/Resources/peel
codesign --force -s - build/Peel.app

# Run smoke & integration test suite (verifies embedded `peel version` exits 0 + roundtrips)
swift test
```

## Installing the Finder Quick Action ("Compress with peel")

The repository includes an Automator Quick Action at `quickaction/Compress with peel.workflow` that calls the embedded `Peel.app/Contents/Resources/peel` binary on your Finder selection using your configured default format and collision-safe naming (`Archive 2.7z`, etc.):

```bash
# Install into your user Services folder:
mkdir -p ~/Library/Services
cp -R "quickaction/Compress with peel.workflow" ~/Library/Services/
/System/Library/CoreServices/pbs -update
```

Or double-click `quickaction/Compress with peel.workflow` in Finder and click **Install**.
If it does not appear immediately when right-clicking files in Finder → **Quick Actions**, enable **Compress with peel** in **System Settings → General → Login Items & Extensions → Finder**.

## CLI Install & Usage

```bash
# Standalone CLI build
swiftc -O peel.swift -o /usr/local/bin/peel
```

```
peel c <input...> -o <output> [-p <password>] [-s <size>]   compress
peel x <archive>  [-o <dir>] [-p <password>]                extract
peel l <archive>                                             list
peel i <file>                                                info
peel formats                                                 show formats
peel version                                                 show version
```

```bash
peel c ~/Desktop/Project -o ~/Desktop/p.7z -p hunter2   # AES-256 encrypted 7z
peel c bigdir -o huge.7z -s 1g                          # split into 1 GB volumes
peel c photos -o backup.zip                             # plain zip
peel x ~/Downloads/thing.rar -o ~/Desktop/out           # extract anything
```

## Design & CLI Contract Notes

- **Embedded engine**: `Peel.app` never shells out to `zip`/`7zz`/`tar` directly — every operation invokes `Contents/Resources/peel` via `Foundation.Process` using its bundle-relative path.
- **Archive layout matches Keka**: dropping a folder archives that folder relative to its parent — `peel c ~/X/Project -o p.zip` puts one `Project/` inside, never absolute paths or loose files.
- **Safe file handling**: output naming appends ` 2`, ` 3`… on collisions so existing archives or folders are never overwritten silently. Opt-in source removal in Settings exclusively uses `NSWorkspace.shared.recycle` (Finder Trash), never `rm`.
- **CLI v0.2.0 notes**:
  - Password creation (`-p`) in `peel.swift` applies to `7z` (AES-256 + `-mhe=on`) and `zip` (legacy Zip 2.0/ZipCrypto); the GUI disables the password field when other creation formats are selected.
  - In `peel.swift` v0.2.0, `extract()` catches `PeelError.toolFailed` across its extractor fallback chain and throws `PeelError.missingTool` after the loop, so wrong-password failures emit `Error: required tool '<engine>' not found...` on `stderr` — surfaced verbatim in the GUI per the CLI contract.
  - `peel x` strips trailing `.\d{3}` volume numbers natively for `.001` sets while `peel i` checks the literal filename; `PeelKit` pairs `peel i` with the `peel formats` catalog so dropping `foo.7z.001` dispatches straight to `peel x`.

MIT license.
