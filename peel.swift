#!/usr/bin/env swift

// peel — a free macOS file archiver with full Keka feature parity
// v0.2.0
//
// Keka's engine, unbundled: Keka ships 16 compiled binaries (34.4 MB) —
// keka7z, kekaunar, kekaunrar, kekatar, kekapigz, kekazstd, kekaxz, ...
// peel drives the same open-source tools from your system instead:
// tar, gzip, bzip2, xz, zstd, brotli, lz4 (system/Homebrew) + 7-Zip.
//
// Feature parity with Keka:
//   • Create: 7Z (AES-256), ZIP (ZipCrypto, split), TAR, GZIP, BZIP2, XZ,
//     LZIP, BROTLI, ZSTD, LZ4, DMG, ISO
//   • Extract: everything above plus RAR, ZIPX, LZMA, EXE, CAB, WIM, MSI,
//     PAX, JAR, WAR, IPA, XIP, APK, APPX, XPI, WPRESS, ISO, DMG, CPGZ,
//     CPIO, CPT, SPK, and more via the 7-Zip fallback extractor
//   • Password encryption: AES-256 (7z), Zip 2.0 legacy (zip) — exactly
//     the same schemes Keka uses
//   • Split archives into volumes (7z -v, zip -s, or `split`)

import Foundation

let version = "0.2.0"

// MARK: - Tool resolution

/// Resolve a tool to an absolute path, searching PATH then common locations.
/// 7-Zip ships as `7zz` in Homebrew's 7zip formula.
enum Tool {
    static let candidates: [String: [String]] = [
        "7zz":       ["/opt/homebrew/bin/7zz", "/usr/local/bin/7zz"],
        "7z":        ["/opt/homebrew/bin/7z", "/usr/local/bin/7z"],
        "unrar":     ["/opt/homebrew/bin/unrar", "/usr/local/bin/unrar"],
        "xz":        ["/opt/homebrew/bin/xz", "/usr/bin/xz"],
        "zstd":      ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd"],
        "brotli":    ["/opt/homebrew/bin/brotli", "/usr/local/bin/brotli"],
        "lz4":       ["/opt/homebrew/bin/lz4", "/usr/local/bin/lz4"],
        "lzip":      ["/opt/homebrew/bin/lzip", "/usr/local/bin/lzip"],
        "lrzip":     ["/opt/homebrew/bin/lrzip", "/usr/local/bin/lrzip"],
        "pigz":      ["/opt/homebrew/bin/pigz", "/usr/local/bin/pigz"],
        "tar":       ["/usr/bin/tar"],
        "gzip":      ["/usr/bin/gzip"],
        "bzip2":     ["/usr/bin/bzip2"],
        "zip":       ["/usr/bin/zip"],
        "unzip":     ["/usr/bin/unzip"],
        "ditto":     ["/usr/bin/ditto"],
        "hdiutil":   ["/usr/bin/hdiutil"],
        "xip":       ["/usr/bin/xip"],
        "split":     ["/usr/bin/split"],
        "cat":       ["/bin/cat"],
    ]

    static func resolve(_ name: String) -> String? {
        // fast path: absolute path already
        if name.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: name) {
            return name
        }
        for path in candidates[name] ?? [] {
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        // search PATH with /usr/bin/which
        let which = Process()
        which.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        which.arguments = [name]
        let pipe = Pipe()
        which.standardOutput = pipe
        which.standardError = Pipe()
        if let _ = try? which.run(), which.waitUntilExit() == () , which.terminationStatus == 0 {
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let out = out, !out.isEmpty { return out }
        }
        return nil
    }

    static func require(_ name: String) throws -> String {
        guard let path = resolve(name) else {
            throw PeelError.missingTool(name)
        }
        return path
    }
}

// MARK: - Process helpers

struct RunResult {
    let status: Int32
    let stdout: Data
    let stderr: String
}

@discardableResult
func run(_ tool: String, _ args: [String], cwd: URL? = nil, stdin: FileHandle? = nil) throws -> RunResult {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: tool)
    task.arguments = args
    if let cwd = cwd { task.currentDirectoryURL = cwd }
    let outPipe = Pipe()
    let errPipe = Pipe()
    task.standardOutput = outPipe
    task.standardError = errPipe
    if let stdin = stdin { task.standardInput = stdin }
    try task.run()
    let out = outPipe.fileHandleForReading.readDataToEndOfFile()
    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    task.waitUntilExit()
    return RunResult(status: task.terminationStatus, stdout: out, stderr: err)
}

@discardableResult
func runChecked(_ tool: String, _ args: [String], cwd: URL? = nil) throws -> RunResult {
    let result = try run(tool, args, cwd: cwd)
    guard result.status == 0 else {
        let err = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        throw PeelError.toolFailed(tool, result.status, err)
    }
    return result
}

/// Run a compressor reading from one file and writing stdout to another.
func pipeFile(_ tool: String, _ args: [String], input: URL, output: URL) throws {
    let result = try run(tool, args)
    guard result.status == 0, !result.stdout.isEmpty else {
        throw PeelError.toolFailed(tool, result.status, result.stderr)
    }
    try result.stdout.write(to: output)
}

// MARK: - Errors

enum PeelError: Error, CustomStringConvertible {
    case missingTool(String)
    case toolFailed(String, Int32, String)
    case unsupported(String, String)
    case badUsage(String)

    var description: String {
        switch self {
        case .missingTool(let name):
            return "required tool '\(name)' not found — install it with: brew install \(name == "7zz" ? "7zip" : name)"
        case .toolFailed(let tool, let status, let err):
            return "\(tool) exited \(status): \(err)"
        case .unsupported(let format, let op):
            return "\(format) is not supported for \(op)"
        case .badUsage(let msg):
            return msg
        }
    }
}

// MARK: - Format registry

struct ArchiveFormat {
    let name: String
    let extensions: [String]
    let canCreate: Bool

    /// Which extractor handles this format (checked in order).
    let extractors: [String]

    static let all: [ArchiveFormat] = [
        // Keka's create formats ------------------------------------------------
        ArchiveFormat(name: "7z", extensions: ["7z"], canCreate: true,
                      extractors: ["7zz", "7z"]),
        ArchiveFormat(name: "zip", extensions: ["zip"], canCreate: true,
                      extractors: ["unzip", "7zz"]),
        ArchiveFormat(name: "tar", extensions: ["tar"], canCreate: true,
                      extractors: ["tar"]),
        ArchiveFormat(name: "gzip", extensions: ["gz"], canCreate: true,
                      extractors: ["gzip"]),
        ArchiveFormat(name: "bzip2", extensions: ["bz2"], canCreate: true,
                      extractors: ["bzip2"]),
        ArchiveFormat(name: "xz", extensions: ["xz"], canCreate: true,
                      extractors: ["xz"]),
        ArchiveFormat(name: "lzip", extensions: ["lz", "lzip", "plz"], canCreate: true,
                      extractors: ["lzip", "7zz"]),
        ArchiveFormat(name: "brotli", extensions: ["br", "bro", "brotli"], canCreate: true,
                      extractors: ["brotli", "7zz"]),
        ArchiveFormat(name: "zstd", extensions: ["zst", "zstd"], canCreate: true,
                      extractors: ["zstd"]),
        ArchiveFormat(name: "lrzip", extensions: ["lrz"], canCreate: true,
                      extractors: ["lrzip", "7zz"]),
        ArchiveFormat(name: "lz4", extensions: ["lz4"], canCreate: true,
                      extractors: ["lz4"]),
        ArchiveFormat(name: "dmg", extensions: ["dmg"], canCreate: true,
                      extractors: ["7zz", "hdiutil"]),
        ArchiveFormat(name: "iso", extensions: ["iso", "cdr"], canCreate: true,
                      extractors: ["7zz", "hdiutil"]),
        ArchiveFormat(name: "wim", extensions: ["wim", "swm"], canCreate: true,
                      extractors: ["7zz"]),

        // tar+compression composites -------------------------------------------
        ArchiveFormat(name: "tar.gz", extensions: ["tar.gz", "tgz", "taz"], canCreate: true,
                      extractors: ["tar"]),
        ArchiveFormat(name: "tar.bz2", extensions: ["tar.bz2", "tbz2", "tbz"], canCreate: true,
                      extractors: ["tar"]),
        ArchiveFormat(name: "tar.xz", extensions: ["tar.xz", "txz"], canCreate: true,
                      extractors: ["tar"]),
        ArchiveFormat(name: "tar.zst", extensions: ["tar.zst", "tzst"], canCreate: true,
                      extractors: ["tar"]),
        ArchiveFormat(name: "tar.lz4", extensions: ["tar.lz4", "tlz4"], canCreate: true,
                      extractors: ["tar", "7zz"]),

        // Keka's extract-only formats -------------------------------------------
        ArchiveFormat(name: "zipx", extensions: ["zipx"], canCreate: false,
                      extractors: ["7zz", "unzip"]),
        ArchiveFormat(name: "rar", extensions: ["rar", "rev"], canCreate: false,
                      extractors: ["unrar", "7zz"]),
        ArchiveFormat(name: "lzma", extensions: ["lzma", "lzma86"], canCreate: false,
                      extractors: ["xz", "7zz"]),
        ArchiveFormat(name: "exe", extensions: ["exe"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "cab", extensions: ["cab"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "msi", extensions: ["msi"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "msix", extensions: ["msix", "appx", "appxbundle", "appxupload"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "xar", extensions: ["xar", "pkg"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "pax", extensions: ["pax"], canCreate: false,
                      extractors: ["7zz", "tar"]),
        ArchiveFormat(name: "cpio", extensions: ["cpio", "cpgz", "cpio.gz"], canCreate: false,
                      extractors: ["7zz", "tar"]),
        ArchiveFormat(name: "cpt", extensions: ["cpt"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "jar", extensions: ["jar", "war", "aar", "ear"], canCreate: false,
                      extractors: ["unzip", "7zz"]),
        ArchiveFormat(name: "ipa", extensions: ["ipa"], canCreate: false,
                      extractors: ["7zz", "unzip"]),
        ArchiveFormat(name: "apk", extensions: ["apk", "apks", "xapk"], canCreate: false,
                      extractors: ["7zz", "unzip"]),
        ArchiveFormat(name: "xpi", extensions: ["xpi"], canCreate: false,
                      extractors: ["7zz", "unzip"]),
        ArchiveFormat(name: "xip", extensions: ["xip"], canCreate: false,
                      extractors: ["xip", "7zz"]),
        ArchiveFormat(name: "wpress", extensions: ["wpress"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "spk", extensions: ["spk"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "lzh", extensions: ["lzh", "lha"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "arj", extensions: ["arj"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "chm", extensions: ["chm", "chi"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "rpm", extensions: ["rpm"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "deb", extensions: ["deb"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "vhd", extensions: ["vhd", "vdi", "vhdx", "qcow", "qcow2", "img"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "hfs", extensions: ["hfs", "hfsx", "apfs", "dmg.apfs"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "ntfs", extensions: ["ntfs", "fat", "fat32", "exfat", "mbr"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "squashfs", extensions: ["squashfs", "simg"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "zpaq", extensions: ["zpaq"], canCreate: false,
                      extractors: ["7zz"]),
        ArchiveFormat(name: "lzop", extensions: ["lzo"], canCreate: false,
                      extractors: ["7zz"]),
    ]

    /// Detect format from a filename, trying longest extensions first so
    /// "tar.gz" wins over "gz" and "dmg.apfs" wins over "apfs".
    static func detect(_ filename: String) -> ArchiveFormat? {
        let lower = filename.lowercased()
        var best: (ArchiveFormat, Int)? = nil
        for format in all {
            for ext in format.extensions where lower.hasSuffix("." + ext) || lower == ext {
                if best == nil || ext.count > best!.1 {
                    best = (format, ext.count)
                }
            }
        }
        return best?.0
    }

    /// List files in an archive.
    func list(_ archive: URL) throws -> [String] {
        for extractorName in extractors {
            guard let tool = Tool.resolve(extractorName) else { continue }
            let result: RunResult
            switch extractorName {
            case "7zz", "7z":
                result = try run(tool, ["l", "-ba", archive.path])
            case "unzip", "tar", "unrar":
                result = try run(tool, ["-l", archive.path])
            case "xip":
                return []
            default:
                result = try run(tool, ["-l", archive.path])
            }
            guard result.status == 0 else { continue }
            let text = String(data: result.stdout, encoding: .utf8) ?? ""
            return text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        }
        throw PeelError.missingTool(extractors.first ?? "7zz")
    }
}

// MARK: - Split size parsing

func parseSplitSize(_ s: String) -> Int64? {
    let lower = s.lowercased()
    var number = lower
    var multiplier: Int64 = 1
    if lower.hasSuffix("k") || lower.hasSuffix("kb") { multiplier = 1000; number = String(lower.dropLast(lower.hasSuffix("kb") ? 2 : 1)) }
    else if lower.hasSuffix("m") || lower.hasSuffix("mb") { multiplier = 1_000_000; number = String(lower.dropLast(lower.hasSuffix("mb") ? 2 : 1)) }
    else if lower.hasSuffix("g") || lower.hasSuffix("gb") { multiplier = 1_000_000_000; number = String(lower.dropLast(lower.hasSuffix("gb") ? 2 : 1)) }
    else if lower.hasSuffix("kib") { multiplier = 1024; number = String(lower.dropLast(3)) }
    else if lower.hasSuffix("mib") { multiplier = 1_048_576; number = String(lower.dropLast(3)) }
    else if lower.hasSuffix("gib") { multiplier = 1_073_741_824; number = String(lower.dropLast(3)) }
    guard let value = Int64(number) else { return nil }
    return value * multiplier
}

// MARK: - Compression

func compress(inputs: [URL], output: URL, formatName: String, password: String?, split: String?) throws {
    guard let format = ArchiveFormat.all.first(where: { $0.name == formatName }) else {
        throw PeelError.unsupported(formatName, "creation")
    }
    guard format.canCreate else {
        throw PeelError.unsupported(formatName, "creation (extract-only)")
    }
    try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

    // All inputs must exist
    for input in inputs where !FileManager.default.fileExists(atPath: input.path) {
        throw PeelError.badUsage("input not found: \(input.path)")
    }
    if FileManager.default.fileExists(atPath: output.path) {
        try FileManager.default.removeItem(at: output)
    }

    // Keka-style archive layout: entries relative to the common parent
    // directory, so `peel c ~/Desktop/Project -o ~/Desktop/p.zip` puts a
    // single "Project/" folder inside the archive, not absolute paths.
    let cwd = commonParent(of: inputs)
    let relativeNames = inputs.map { $0.lastPathComponent }

    // Split volume sizes: 7z/zip have native support; others use `split`
    let splitBytes = split.flatMap { parseSplitSize($0) }
    if let split = split, splitBytes == nil {
        throw PeelError.badUsage("bad split size '\(split)' — use e.g. 100m, 1g")
    }

    switch format.name {
    case "7z":
        let sevenZip = try Tool.require("7zz")
        // AES-256 header+content encryption: -mh=on isn't needed; 7z AE-2 is
        // the default when a password is given. -mhe=on also encrypts names.
        var args = ["a", "-t7z", "-bd", "-y", output.path] + relativeNames
        if let password = password {
            args.insert("-p\(password)", at: 1)
            args.insert("-mhe=on", at: 2)
        }
        if let bytes = splitBytes { args.append("-v\(bytes)b") }
        try runChecked(sevenZip, args, cwd: cwd)

    case "zip":
        // Keka uses Zip 2.0 legacy encryption for zip — /usr/bin/zip -P is
        // exactly that scheme. Split archives via -s.
        let zip = try Tool.require("zip")
        var args = ["-r", "-X", "-q"]
        if let password = password { args += ["-P", password] }
        if let split = split {
            guard parseSplitSize(split) ?? 0 >= 65_536 else {
                throw PeelError.badUsage("zip split size must be at least 64 KB (Info-ZIP limit) — try -s 100k or larger")
            }
            args += ["-s", split]
        }
        args += [output.path] + relativeNames
        args += ["-x", "*.DS_Store", "*/.DS_Store"]
        try runChecked(zip, args, cwd: cwd)

    case "tar":
        let tar = try Tool.require("tar")
        try runChecked(tar, ["-cf", output.path] + relativeNames, cwd: cwd)

    case "gzip", "bzip2", "xz", "zstd", "lz4", "brotli", "lzip", "lrzip":
        // Single-stream formats can't wrap a folder directly. For a folder,
        // fall through to the tar.<ext> composite — the same layout Keka
        // produces. Raw files still get the plain single stream.
        let isDir = inputs.count == 1 && (try? inputs[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        if isDir {
            let composite: String?
            switch format.name {
            case "gzip": composite = "tar.gz"
            case "bzip2": composite = "tar.bz2"
            case "xz": composite = "tar.xz"
            case "zstd": composite = "tar.zst"
            case "lz4": composite = "tar.lz4"
            default: composite = nil  // brotli/lzip/lrzip keep tar+stream
            }
            if let composite = composite {
                try compress(inputs: inputs, output: output,
                             formatName: composite, password: nil, split: split)
                return
            }
        }
        let tar = try Tool.require("tar")
        let tmpTar = FileManager.default.temporaryDirectory
            .appendingPathComponent("peel-\(UUID().uuidString).tar")
        try runChecked(tar, ["-cf", tmpTar.path] + relativeNames, cwd: cwd)
        defer { try? FileManager.default.removeItem(at: tmpTar) }
        let streamTool = try Tool.require(streamToolName(for: format.name))
        try pipeFile(streamTool, streamArgs(tool: format.name) + ["-c", tmpTar.path], input: tmpTar, output: output)
        if let bytes = splitBytes { try splitFile(output, chunkBytes: bytes) }

    case "tar.gz", "tar.bz2", "tar.xz", "tar.zst", "tar.lz4":
        let tar = try Tool.require("tar")
        let flag: String
        switch format.name {
        case "tar.gz": flag = "-z"
        case "tar.bz2": flag = "-j"
        case "tar.xz": flag = "-J"
        case "tar.zst": flag = "--zstd"
        default: flag = "-I\(try Tool.require("lz4")) -cd"
        }
        var args = ["-cf", output.path]
        if format.name != "tar.lz4" { args.append(flag) }
        else { args[0] = "-cf" }
        args += relativeNames
        if format.name == "tar.lz4" {
            // tar -I runs the compressor itself
            try runChecked(tar, ["-cf", output.path, "-I", "\(try Tool.require("lz4")) -cd"] + relativeNames, cwd: cwd)
        } else {
            try runChecked(tar, args, cwd: cwd)
        }

    case "dmg":
        let hdiutil = try Tool.require("hdiutil")
        // UDZO = compressed (like Keka's default dmg); -srcfolder for dirs
        try runChecked(hdiutil, ["create", "-format", "UDZO",
                                 "-srcfolder", inputs.map { $0.path }.joined(separator: ","),
                                 "-ov", output.path])

    case "iso":
        let hdiutil = try Tool.require("hdiutil")
        try runChecked(hdiutil, ["create", "-format", "UDTO", "-fs", "ISO9660-Joliet",
                                 "-srcfolder", inputs.map { $0.path }.joined(separator: ","),
                                 "-ov", output.path])

    case "wim":
        let sevenZip = try Tool.require("7zz")
        try runChecked(sevenZip, ["a", "-twim", "-bd", "-y", output.path] + relativeNames, cwd: cwd)

    default:
        throw PeelError.unsupported(format.name, "creation")
    }
}

func streamToolName(for format: String) -> String {
    switch format {
    case "gzip": return "gzip"
    case "bzip2": return "bzip2"
    case "xz": return "xz"
    case "zstd": return "zstd"
    case "lz4": return "lz4"
    case "brotli": return "brotli"
    case "lzip": return "lzip"
    case "lrzip": return "lrzip"
    default: return format
    }
}

func streamArgs(tool: String) -> [String] {
    switch tool {
    case "lrzip": return []       // lrzip needs -o or stdout flag differs
    case "brotli": return ["-q", "11"]
    case "zstd": return ["-19"]
    default: return []
    }
}

/// Generic byte-level split for formats without native volumes (Keka's split).
func splitFile(_ file: URL, chunkBytes: Int64) throws {
    let split = try Tool.require("split")
    let dir = file.deletingLastPathComponent()
    let base = file.deletingPathExtension().lastPathComponent
    let ext = file.pathExtension
    let result = try run(split, ["-b", "\(chunkBytes)", file.path, "\(dir.path)/\(base).\(ext)."])
    guard result.status == 0 else { throw PeelError.toolFailed("split", result.status, result.stderr) }
    try FileManager.default.removeItem(at: file)
}

func commonParent(of urls: [URL]) -> URL {
    guard let first = urls.first else { return URL(fileURLWithPath: FileManager.default.currentDirectoryPath) }
    var parent = first.deletingLastPathComponent()
    for url in urls.dropFirst() {
        var p = url.deletingLastPathComponent()
        while parent.path != p.path && p.pathComponents.count > 1 {
            p = p.deletingLastPathComponent()
            if p.path == "/" { break }
        }
        if p.path != parent.path { parent = p }
    }
    return parent
}

// MARK: - Extraction

func extract(archive: URL, outputDir: URL, password: String?) throws {
    guard FileManager.default.fileExists(atPath: archive.path) else {
        throw PeelError.badUsage("archive not found: \(archive.path)")
    }
    // Multi-volume archives: foo.7z.001 / split zips (foo.zip + foo.z01).
    // Strip the trailing volume number to detect the underlying format.
    // No rejoining needed: 7zz reads .001 sets and split zips natively,
    // and the extractor fallback chain (unzip → 7zz) skips tools that
    // reject multi-volume archives.
    let baseName = archive.lastPathComponent
        .replacingOccurrences(of: #"\.\d{3}$"#, with: "", options: .regularExpression)
    guard let format = ArchiveFormat.detect(baseName) ?? ArchiveFormat.detect(archive.lastPathComponent) else {
        throw PeelError.unsupported(archive.pathExtension.isEmpty ? "unknown" : ".\(archive.pathExtension)", "extraction")
    }
    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

    for extractorName in format.extractors {
        guard let tool = Tool.resolve(extractorName) else { continue }
        do {
            try extract(with: tool, extractorName, archive: archive, outputDir: outputDir, password: password)
            return
        } catch PeelError.toolFailed {
            continue  // try the next extractor
        }
    }
    throw PeelError.missingTool(format.extractors.first ?? "7zz")
}

func extract(with tool: String, _ extractorName: String, archive: URL, outputDir: URL, password: String?) throws {
    switch extractorName {
    case "7zz", "7z":
        var args = ["x", "-bd", "-y", "-o\(outputDir.path)"]
        args.append(password.map { "-p\($0)" } ?? "-p")  // bare -p prompts; -p"" fails cleanly
        if password == nil { args.removeLast() }         // no password: omit
        args.append(archive.path)
        try runChecked(tool, args)

    case "unzip":
        var args = ["-o", "-q"]
        if let password = password { args += ["-P", password] }
        args += [archive.path, "-d", outputDir.path]
        try runChecked(tool, args)

    case "tar":
        try runChecked(tool, ["-xf", archive.path, "-C", outputDir.path])

    case "gzip", "bzip2", "xz", "zstd", "lz4", "brotli", "lzip", "lrzip":
        // single stream: decompress to stdout, write beside the archive
        let result = try run(tool, ["-dc", archive.path])
        guard result.status == 0 else {
            throw PeelError.toolFailed(extractorName, result.status, result.stderr)
        }
        // strip known extensions for the output name
        var name = archive.deletingPathExtension().lastPathComponent
        // Sniff for tar magic ("ustar" at offset 257) — a .gz/.xz/etc that
        // contains a tarball gets untarred regardless of its filename.
        let looksLikeTar = result.stdout.count >= 262
            && String(data: result.stdout.subdata(in: 257..<262), encoding: .utf8) == "ustar"
        if looksLikeTar {
            // it was a tar.<compression>: untar the inner stream
            let tmpTar = FileManager.default.temporaryDirectory
                .appendingPathComponent("peel-\(UUID().uuidString).tar")
            try result.stdout.write(to: tmpTar)
            defer { try? FileManager.default.removeItem(at: tmpTar) }
            let tar = try Tool.require("tar")
            try runChecked(tar, ["-xf", tmpTar.path, "-C", outputDir.path])
            return
        }
        if name.isEmpty { name = archive.lastPathComponent + ".out" }
        try result.stdout.write(to: outputDir.appendingPathComponent(name))

    case "unrar":
        var args = ["x", "-o+", "-y"]
        if let password = password { args += ["-p\(password)"] }
        args += [archive.path, outputDir.path + "/"]
        try runChecked(tool, args)

    case "hdiutil":
        // mount, copy contents, unmount — Keka extracts dmg to a folder
        let mountPoint = FileManager.default.temporaryDirectory
            .appendingPathComponent("peel-mount-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        try runChecked(tool, ["attach", archive.path, "-mountpoint", mountPoint.path, "-nobrowse", "-readonly", "-quiet"])
        defer { try? run(tool, ["detach", mountPoint.path, "-quiet"]) }
        let ditto = try Tool.require("ditto")
        try runChecked(ditto, [mountPoint.path, outputDir.path])

    case "xip":
        try runChecked(tool, ["-x", archive.path, "--output", outputDir.path])

    default:
        throw PeelError.unsupported(formatNameSafe(extractorName), "extraction")
    }
}

private func formatNameSafe(_ s: String) -> String { s }

// MARK: - CLI

func printHelp() {
    print("""
    peel v\(version) — free macOS file archiver (Keka feature parity)

    USAGE
      peel c <input...> -o <output> [-p <password>] [-s <size>]   compress
      peel x <archive>  [-o <dir>] [-p <password>]                extract
      peel l <archive>                                             list
      peel i <file>                                                info
      peel formats                                                 formats

    OPTIONS
      -o, --output <path>    output file (compress) or directory (extract)
      -p, --password <pass>   encrypt (7z: AES-256, zip: legacy ZipCrypto —
                             the exact schemes Keka uses)
      -s, --split <size>     split into volumes, e.g. 100m, 1g, 500k
      -f, --format <name>    force output format (default: from extension)

    FORMATS
      Create:  7z  zip  tar  gzip  bzip2  xz  lzip  brotli  zstd  lz4
               lrzip  dmg  iso  wim  tar.gz  tar.bz2  tar.xz  tar.zst
      Extract: everything above, plus rar zipx lzma exe cab wim msi msix
               appx xar pax cpio cpgz cpt jar war aar ipa apk xpi xip
               wpress spk lzh arj chm rpm deb vhd hfs squashfs ...
               (Keka's full extract list, via the 7-Zip fallback engine)

    EXAMPLES
      peel c ~/Desktop/Project -o ~/Desktop/p.7z -p hunter2
      peel c bigdir -o huge.7z -s 1g                # split volumes
      peel c photos -o backup.zip                   # plain zip
      peel x ~/Downloads/thing.rar -o ~/Desktop/out
      peel l backup.zip
    """)
}

func main() {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let command = args.first else { printHelp(); exit(0) }

    // option parser shared by subcommands
    func option(_ short: String, _ long: String) -> String? {
        guard let i = args.firstIndex(of: short) ?? args.firstIndex(of: long),
              i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    func hasFlag(_ short: String, _ long: String) -> Bool {
        args.contains(short) || args.contains(long)
    }
    let positional = args.dropFirst().filter { arg in
        !arg.hasPrefix("-") || arg == "-"
    }.filter { arg in
        // remove values that follow an option flag
        if let i = args.firstIndex(of: arg), i > 0 {
            let prev = args[i - 1]
            let optionFlags: Set<String> = ["-o", "--output", "-p", "--password", "-s", "--split", "-f", "--format"]
            if optionFlags.contains(prev) { return false }
        }
        return true
    }

    do {
        switch command {
        case "c", "compress", "a":
            let inputs = positional.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            guard !inputs.isEmpty, let out = option("-o", "--output") else {
                print("Error: provide inputs and -o <output>\n"); printHelp(); exit(1)
            }
            let output = URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
            let formatName = option("-f", "--format")
                ?? ArchiveFormat.detect(output.lastPathComponent)?.name
                ?? "zip"
            try compress(inputs: inputs, output: output, formatName: formatName,
                         password: option("-p", "--password"),
                         split: option("-s", "--split"))
            print("✓ \(output.path)")

        case "x", "extract", "e":
            guard let archiveName = positional.first else {
                print("Error: provide an archive\n"); printHelp(); exit(1)
            }
            let archive = URL(fileURLWithPath: (archiveName as NSString).expandingTildeInPath)
            let out = option("-o", "--output")
                ?? archive.deletingLastPathComponent().appendingPathComponent(
                    archive.deletingPathExtension().lastPathComponent).path
            let outputDir = URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
            try extract(archive: archive, outputDir: outputDir, password: option("-p", "--password"))
            print("✓ extracted to \(outputDir.path)")

        case "l", "list":
            guard let archiveName = positional.first else { print("Error: provide an archive"); exit(1) }
            let archive = URL(fileURLWithPath: (archiveName as NSString).expandingTildeInPath)
            let lines = try ArchiveFormat.detect(archive.lastPathComponent)?.list(archive) ?? []
            lines.forEach { print($0) }

        case "i", "info":
            guard let fileName = positional.first else { print("Error: provide a file"); exit(1) }
            let file = URL(fileURLWithPath: (fileName as NSString).expandingTildeInPath)
            let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
            let size = attrs[.size] as? Int64 ?? 0
            let format = ArchiveFormat.detect(file.lastPathComponent)
            print("File:    \(file.lastPathComponent)")
            print("Size:    \(size) bytes")
            print("Format:  \(format?.name ?? "unknown")")
            if let format = format {
                print("Create:  \(format.canCreate ? "yes" : "no (extract-only)")")
                print("Engines: \(format.extractors.joined(separator: " → "))")
            }

        case "formats":
            print("Create:")
            ArchiveFormat.all.filter(\.canCreate).forEach { print("  \($0.name)\t\($0.extensions.joined(separator: ", "))") }
            print("\nExtract-only:")
            ArchiveFormat.all.filter { !$0.canCreate }.forEach { print("  \($0.name)\t\($0.extensions.joined(separator: ", "))") }

        case "version":
            print("peel v\(version)")

        case "help", "-h", "--help":
            printHelp()

        default:
            print("Unknown command: \(command)\n"); printHelp(); exit(1)
        }
    } catch let error as PeelError {
        fputs("Error: \(error)\n", stderr)
        exit(1)
    } catch {
        fputs("Error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

main()
