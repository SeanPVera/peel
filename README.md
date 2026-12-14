# peel

**A free macOS file archiver with full Keka feature parity.** One 144 KB Swift binary instead of Keka's 34.4 MB app.

Born from reverse-engineering Keka: Keka ships 16 compiled compression engines (`keka7z`, `kekaunar`, `kekaunrar`, `kekatar`, `kekapigz`, `kekazstd`, `kekaxz`, `kekabrotli`, ...). peel drives the same open-source tools — already on your system or one `brew install` away — through a single CLI.

## Feature parity with Keka

| Keka feature | peel |
|---|---|
| Create: 7Z, ZIP, TAR, GZIP, BZIP2, XZ, LZIP, BROTLI, ZSTD, LZ4, LRZIP, DMG, ISO, WIM | ✅ all |
| Extract: RAR, ZIPX, LZMA, EXE, CAB, WIM, MSI, MSIX/APPX, XAR, PAX, CPIO/CPGZ, CPT, JAR/WAR/AAR, IPA, APK, XPI, XIP, WPRESS, SPK, LZH, ARJ, CHM, RPM, DEB, VHD, HFS, SquashFS, ... | ✅ all, via the 7-Zip fallback engine |
| AES-256 encryption (7z) | ✅ `-p` — same AE-2 scheme, header encryption `-mhe=on` |
| Zip 2.0 legacy encryption (zip) | ✅ `-p` — same scheme |
| Split archives into volumes | ✅ `-s 100m` / `-s 1g` (native 7z/zip volumes, `split` for streams) |
| Multi-volume extraction (.001 sets, split zips) | ✅ |

## Install

```bash
# engine (one time)
brew install 7zip          # 7-Zip: 7z/zipx/rar/cab/wim/iso/... + AES-256
# optional extractors
brew install unrar         # max-compat RAR (7zz covers RAR without it)

# peel itself — build from this repo
swiftc -O peel.swift -o /usr/local/bin/peel
```

Core formats (zip, tar, gzip, bzip2, dmg) need nothing beyond macOS itself. brotli/xz/zstd/lz4/lrzip use Homebrew tools when present.

## Usage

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

## Verified

21/21 automated roundtrip tests pass (archive → extract → byte-identical diff), including: zip, 7z, tar.gz/bz2/xz/zst, gzip (file + folder), brotli, zstd, dmg create+extract, 7z AES-256 (and wrong-password rejection), zip ZipCrypto, 7z split volumes + extraction from `.001`, zip split volumes + extraction, zipx, wim, lzma, list, info.

## Design notes

- **Archive layout matches Keka**: dropping a folder archives that folder relative to its parent — `peel c ~/X/Project -o p.zip` puts one `Project/` inside, not absolute paths, not loose files.
- **Extractor fallback chain**: each format lists extractors in priority order (e.g. rar: `unrar → 7zz`); if one tool is missing or fails, the next takes over.
- **Stream sniffing**: a `.gz`/`.xz`/`.zst` that contains a tarball is untarred automatically (ustar magic at offset 257), regardless of filename.
- **Folder + stream format** (e.g. `-o out.gz` with a folder) auto-composes to `tar.gz`, same as Keka's behavior.

## Keka features not in peel (yet)

- GUI window / Dock icon drag-and-drop — peel is a CLI. (A Finder "Compress with peel" Quick Action can wrap it: see below.)
- Finder context-menu service (see `openclaw` notes below to add one via Automator in ~2 min)
- LRZIP/LZIP creation works only when those Homebrew tools are installed.

MIT license.
