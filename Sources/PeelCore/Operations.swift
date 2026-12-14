import Foundation
import Darwin

public enum SplitUnit: String, CaseIterable {
    case kb = "KB", mb = "MB", gb = "GB"

    public func argument(_ value: String, for format: Format) throws -> String? {
        let text = value.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let factor: Int64
        switch self {
        case .kb: factor = 1_000
        case .mb: factor = 1_000_000
        case .gb: factor = 1_000_000_000
        }
        guard text.allSatisfy({ $0.isNumber }), let n = Int64(text), n > 0, n <= Int64.max / factor else {
            throw PeelError("Enter a positive whole number for the volume size, or leave it blank.")
        }
        if format.name == "zip" && n * factor < 65_536 {
            throw PeelError("ZIP volumes need at least 64 KiB (65,536 bytes). Enter 66 KB or more, or leave the size blank.")
        }
        return "\(n)" + rawValue.prefix(1).lowercased()
    }
}

public struct Options {
    public let format: Format
    public let password: String
    public let split: String
    public let unit: SplitUnit

    public init(format: Format, password: String = "", split: String = "", unit: SplitUnit = .mb) {
        self.format = format
        self.password = password
        self.split = split
        self.unit = unit
    }

    func arguments(for urls: [URL]) throws -> [String] {
        guard format.canCreate else { throw PeelError("Choose a format that supports compression.") }
        // peel 0.2 passes basenames to its tools and uses a common working directory.
        guard let first = urls.first, urls.allSatisfy({
            $0.deletingLastPathComponent().path == first.deletingLastPathComponent().path
        }) else { throw PeelError("Choose items from one folder. This version of peel can’t safely combine different locations.") }
        for url in urls {
            let name = url.lastPathComponent
            guard !name.hasPrefix("-"), !name.hasPrefix("@"), !name.contains("*"), !name.contains("?"),
                  url.path != "/", !name.contains("\n"), !name.contains("\r") else {
                throw PeelError("peel can’t safely pass “\(name)” to its archive tools. Rename it before compressing.")
            }
        }
        var args = ["-f", format.name]
        if !password.isEmpty {
            guard format.supportsPassword else { throw PeelError("Choose 7z or ZIP to use a password.") }
            // The engine scans the complete argument vector for switches.
            guard !["-o","--output","-s","--split","-p","--password","-f","--format"].contains(password) else {
                throw PeelError("This password matches a peel command option. Choose a different password.")
            }
            args += ["-p", password]
        }
        if let size = try unit.argument(split, for: format) {
            guard format.supportsSplit else { throw PeelError("This format doesn’t support split volumes.") }
            if ["gzip","bzip2","xz","zstd","lz4"].contains(format.name), urls.count == 1,
               try first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                throw PeelError("peel can’t split this folder in \(format.name). Choose 7z or ZIP for split folders.")
            }
            args += ["-s", size]
        }
        return args
    }
}

private let files = FileManager.default

private func numbered(_ stem: String, _ index: Int) -> String {
    index == 1 ? stem : "\(stem) \(index)"
}

private func exists(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0
}

extension Engine {
    public func compress(_ inputs: [URL], options: Options) throws -> URL {
        let flags = try options.arguments(for: inputs)
        let parent = inputs[0].deletingLastPathComponent()
        let stem = inputs.count == 1 ? inputs[0].lastPathComponent : "Archive"
        let ext = options.format.ext
        // peel c removes an existing output. Give it an exclusive sibling directory,
        // then publish with no-replace renames, including every part of a split set.
        let stage = parent.appendingPathComponent(".peel-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { rmdir(stage.path) } // only an empty, app-created scratch directory
        let target = stage.appendingPathComponent("\(stem).\(ext)")
        try perform(["c"] + inputs.map(\.path) + ["-o", target.path] + flags, expecting: target)
        let parts = try files.contentsOfDirectory(at: stage, includingPropertiesForKeys: nil)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !parts.isEmpty, parts.allSatisfy({ $0.lastPathComponent.hasPrefix(stem + ".") }) else {
            throw PeelError("peel didn’t produce the expected archive. Check \(stage.path).")
        }
        let suffixes = parts.map { String($0.lastPathComponent.dropFirst(stem.count)) }
        let main = parts.firstIndex(where: { $0.lastPathComponent == target.lastPathComponent }) ?? 0
        for number in 1...Int.max {
            let name = numbered(stem, number)
            let destinations = suffixes.map { parent.appendingPathComponent(name + $0) }
            let reserved = [".\(ext)", ".\(ext).001", ".\(ext).aa"] + (ext == "zip" ? [".z01"] : [])
            if reserved.contains(where: { exists(parent.appendingPathComponent(name + $0)) })
                || destinations.contains(where: exists) { continue }

            for (source, destination) in zip(parts, destinations) {
                guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                    throw PeelError("Couldn’t save \(destination.path). Unmoved parts remain in \(stage.path).")
                }
            }
            return destinations[main]
        }
        throw PeelError("Couldn’t find an available archive name.")
    }

    public func extract(_ archive: URL, password: String? = nil) throws -> URL {
        let parent = archive.deletingLastPathComponent()
        let stem = archive.deletingPathExtension().lastPathComponent
        for number in 1...Int.max {
            let destination = parent.appendingPathComponent(numbered(stem, number), isDirectory: true)
            // Never ask x (which enables overwrites) to merge into a pre-existing directory.
            guard mkdir(destination.path, 0o755) == 0 else {
                if errno == EEXIST { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            do {
                var args = ["x", archive.path, "-o", destination.path]
                if let password, !password.isEmpty { args += ["-p", password] }
                try perform(args, expecting: destination)
                return destination
            } catch {
                rmdir(destination.path) // never removes files or a nonempty folder
                throw error
            }
        }
        throw PeelError("Couldn’t find an available extraction folder.")
    }
}
