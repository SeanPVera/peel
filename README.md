# peel

A free native macOS archiver. Drop files on the floating window or Dock icon to create an archive. Drop an archive to extract it. The AppKit and SwiftUI app runs the same standalone Swift CLI documented below.

## Build and run the Mac app

Requires macOS 13 or later, Apple's Swift 5.9+ toolchain and Command Line Tools. Install 7-Zip for the default 7z format and additional extractors. ZIP, tar, gzip, bzip2 and DMG can use macOS tools alone.

```sh
brew install 7zip
swift build -c release
.build/release/smoke-test
APP="$(.build/release/smoke-test --path)"
open "$APP"
```

A plain `swift build` builds the debug bundle. Use `.build/debug/smoke-test` in that case. The SwiftPM plugin compiles `peel.swift` with `swiftc -O`, generates the icon and document types, assembles `peel.app` in its output directory and signs it locally. The smoke test runs **that bundle’s** `Contents/Resources/peel version`. Copy the entire app to Applications to keep it across clean builds. Use `open -R "$APP"` to locate it in Finder.

The app is ad-hoc signed for local use. For distribution, sign the embedded CLI first and the enclosing app second with a Developer ID Application identity, hardened runtime and timestamp. Verify with `codesign --verify --deep --strict`, then notarize and staple the distribution build. No special entitlements are needed for local use.

## Using peel

- **Automatic** runs `peel i` on each item. A selection of archives extracts into separate folders. Other selections compress together. For a volume set, select just the first `.7z.001` file or the main `.zip` and leave the other parts beside it.
- **Settings** (⌘,) lets you change the default format and choose Automatic, Ask, Compress or Extract. The main picker changes the current session. To set a Finder default, choose an extension and click **Set as Default App**. macOS associates the whole file type. The app never changes defaults on launch.
- **Output** stays beside the input. One item keeps its full name, for example `Notes.txt.7z`. Multiple items become `Archive.7z`. Extraction removes the last extension for the enclosing folder name. Existing names are preserved with numbered alternatives such as `Notes 2.7z`. Click a success notification or the last result in the window to reveal it in Finder.
- **Passwords** are optional for 7z (AES-256 including file names) and ZIP (legacy ZipCrypto). Passwords are passed through the CLI's `-p` argument and are never saved to preferences. Local process inspection may expose command-line arguments. Use **File → Extract with Password…** (⇧⌘O) for encrypted archives with the current CLI.
- **Split size** accepts positive whole KB, MB or GB. Leave it blank for one file. Use 7z or ZIP for split folders. The app disables unsupported options. The CLI uses decimal units and checks ZIP against 65,536 bytes, so 66 KB is the first accepted whole KB value.
- **Trash** is off initially. If enabled, only successful compression in the app sends sources to Trash through `NSWorkspace.recycle`. Extraction and the Quick Action always keep their inputs. The GUI stages new archives in a private sibling folder and uses exclusive renames to avoid overwrites. Partial results from failed jobs can remain in the extraction folder or a hidden `.peel-…` staging directory.
- **Dock** stays available after ⌘W. Click the Dock icon or press ⌘1 in peel to bring back the drop window. Use ⌘Q to quit when the queue is idle.

## Finder Quick Action

1. Put the built `peel.app` in Applications or your user Applications folder.
2. In Finder, double-click [Compress with peel.workflow](quickaction/Compress%20with%20peel.workflow) and choose **Install**. Alternatively, copy the complete workflow into `~/Library/Services/`.
3. Select one or more items in the same folder. Control-click and choose **Quick Actions → Compress with peel**. If hidden, check **Services** or enable the workflow in System Settings under Keyboard → Keyboard Shortcuts → Services → Files and Folders.

The workflow passes Finder paths as separate arguments to a Run Shell Script action. It creates a collision-safe 7z beside the selection with the app's embedded binary. It works independently of the GUI's current settings.

### Shortcuts alternative

Create a shortcut named **Compress with peel**. In Details, enable **Use as Quick Action** and **Finder**. Set the shortcut to receive **Files** and **Folders**. Add **Run Shell Script**, select **zsh**, use **Shortcut Input**, and set **Pass Input** to **as arguments**. Paste the script printed by this command from the repository root and save the shortcut. This uses the same script as the Automator action.

```sh
plutil -extract actions.0.action.ActionParameters.COMMAND_STRING raw -o - \
  "quickaction/Compress with peel.workflow/Contents/document.wflow"
```

## Testing and current CLI limits

Run `scripts/test.sh -c release` with Swift 6 and 7-Zip for the smoke test and integration suite. It exercises folder layout, Unicode paths, numbering, multiple inputs, encryption, invalid passwords, real 7z and ZIP volume sets, format parsing and split validation. Test data lives in temporary directories.

- In CLI v0.2.0, the extractor fallback loop discards tool errors. With the tested 7-Zip installation, missing and wrong passwords both produce the same “required tool '7zz' not found” message. The app shows the exact error. It prompts and retries once when the engine actually reports a password error. Automatic password detection requires a CLI fix.
- `peel i` identifies files by name and reports `.7z.001` as unknown. The documented first-volume case goes directly to `peel x` unchanged. Split creation may report the nominal archive name, so Finder reveals the first existing part.
- The CLI passes basenames to its tools. The GUI rejects compression across different parent folders and names that could be interpreted as switches, list files or wildcards. Availability of individual stream formats depends on the tools installed on the Mac.

## CLI formats

| Keka feature | peel |
|---|---|
| Create: 7Z, ZIP, TAR, GZIP, BZIP2, XZ, LZIP, BROTLI, ZSTD, LZ4, LRZIP, DMG, ISO, WIM | ✅ all |
| Extract: RAR, ZIPX, LZMA, EXE, CAB, WIM, MSI, MSIX/APPX, XAR, PAX, CPIO/CPGZ, CPT, JAR/WAR/AAR, IPA, APK, XPI, XIP, WPRESS, SPK, LZH, ARJ, CHM, RPM, DEB, VHD, HFS, SquashFS, ... | ✅ all, via the 7-Zip fallback engine |
| AES-256 encryption (7z) | ✅ `-p` — same AE-2 scheme, header encryption `-mhe=on` |
| Zip 2.0 legacy encryption (zip) | ✅ `-p` — same scheme |
| Split archives into volumes | ✅ `-s 100m` / `-s 1g` (native 7z/zip volumes, `split` for streams) |
| Multi-volume extraction (.001 sets, split zips) | ✅ |

## Install the standalone CLI

```bash
# engine (one time)
brew install 7zip          # 7-Zip: 7z/zipx/rar/cab/wim/iso/... + AES-256
# optional extractors
brew install unrar         # max-compat RAR (7zz covers RAR without it)

# peel itself — build from this repo
swiftc -O peel.swift -o /usr/local/bin/peel
```

Core formats (zip, tar, gzip, bzip2, dmg) need nothing beyond macOS itself. brotli/xz/zstd/lz4/lrzip use Homebrew tools when present.

## CLI usage

```
peel c <input...> -o <output> [-p <password>] [-s <size>]   compress
peel x <archive>  [-o <dir>] [-p <password>]                extract
peel l <archive>                                             list
peel i <file>                                                info
peel formats                                                 show formats
```

```bash
peel c ~/Desktop/Project -o ~/Desktop/p.7z -p hunter2   # AES-256 encrypted 7z
peel c bigdir -o huge.7z -s 1g                          # split into 1 GB volumes
peel c photos -o backup.zip                             # plain zip
peel x ~/Downloads/thing.rar -o ~/Desktop/out           # extract anything
```

## CLI test history

21/21 automated roundtrip tests pass (archive → extract → byte-identical diff), including: zip, 7z, tar.gz/bz2/xz/zst, gzip (file + folder), brotli, zstd, dmg create+extract, 7z AES-256 (and wrong-password rejection), zip ZipCrypto, 7z split volumes + extraction from `.001`, zip split volumes + extraction, zipx, wim, lzma, list, info.

## Design notes

- **Archive layout matches Keka**: dropping a folder archives that folder relative to its parent — `peel c ~/X/Project -o p.zip` puts one `Project/` inside, not absolute paths, not loose files.
- **Extractor fallback chain**: each format lists extractors in priority order (e.g. rar: `unrar → 7zz`); if one tool is missing or fails, the next takes over.
- **Stream sniffing**: a `.gz`/`.xz`/`.zst` that contains a tarball is untarred automatically (ustar magic at offset 257), regardless of filename.
- **Folder + stream format** (e.g. `-o out.gz` with a folder) auto-composes to `tar.gz`, same as Keka's behavior.

MIT license.
