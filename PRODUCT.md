# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos

## Users

Primary users are people on a Mac who need to compress files or extract archives without a large third-party suite. They arrive with files already in Finder, drop them, and expect the archive or extracted folder to appear with as little ceremony as the job allows.

Confirmed by the product owner on 2026-12-22: design for this user, job, and macOS utility positioning.

## Product Purpose

Peel is a free macOS file archiver. Success is a drop that compresses or extracts correctly, with format, password, and split options available when the job needs them, and out of the way when it does not.

## Positioning

A tiny native macOS GUI around a small pure-Swift CLI engine, offering Keka-level format coverage by driving open-source tools already on the system or available through Homebrew, instead of shipping a large bundle of compiled engines.

## Operating Context

- Finder drag-and-drop onto a floating window, the Dock icon, or an open panel
- Finder “Compress with peel” Quick Action
- CLI: `peel c`, `peel x`, `peel l`, `peel i`, `peel formats`, `peel version`
- Encrypted archives prompt for a password on extract
- Optional source removal uses Finder Trash only (`NSWorkspace.recycle`)
- Core formats work with macOS tools; 7z/RAR/CAB/WIM and similar need `7zip` (and optionally `unrar`)

## Capabilities and Constraints

- Create and extract the format set documented in README.md, including AES-256 for 7z and ZipCrypto for zip
- Password creation applies only to 7z and zip in the current CLI
- Split archives into volumes; ZIP split volumes must be at least 64 KB
- Collision-safe output names; never silently overwrite
- The GUI invokes the embedded `peel` binary; it does not shell out to zip/7zz/tar directly
- macOS 13+, Swift 6
- Confirmed 2026-12-22: the redesign may add a fuller main window alongside the floating drop window
- Confirmed 2026-12-22: existing behavior, copy, and chrome are all open to revision if they do not earn their place. The product job (compress and extract) stays.

## Brand Commitments

- Name: Peel
- Existing generated app icon: warm citrus parcel with a peeled corner and zipper motif (`scripts/generate-icon.swift`)
- No other binding visual system was confirmed

## Evidence on Hand

- README.md feature table and CLI contract
- App sources under `Sources/PeelApp/`
- No testimonials, customer quotes, benchmarks, or marketing claims beyond the repository itself. Future work must not invent those.

## Product Principles

- The drop is the job. Options appear when they change the outcome.
- Every control, label, and window earns its place or is removed.
- Native Mac behavior beats custom chrome.
- Safe file handling: Trash, collision-safe names, verbatim engine errors.
- The GUI stays a thin, honest wrapper around the CLI contract.

## Accessibility & Inclusion

No product-specific standard was confirmed. Native macOS controls, keyboard access, and readable type are expected for a utility used at the desk.

## Open decisions

- Visual world and surface composition are not yet chosen.
- Whether the current citrus icon remains the identity mark is undecided; the owner said the icon is not required to stay.
