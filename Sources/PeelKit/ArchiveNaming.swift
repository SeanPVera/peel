import Foundation

public enum ArchiveNaming {
    /// Computes Keka/Finder-style archive output URL next to inputs without overwriting existing files.
    /// - Single item: `<item name>.<ext>` next to the item
    /// - Multiple items: `Archive.<ext>` next to the first item
    /// - Collisions: `<base> 2.<ext>`, `<base> 3.<ext>`, ...
    public static func compressOutputURL(
        for inputs: [URL],
        formatExtension ext: String,
        fileManager: FileManager = .default
    ) -> URL {
        let directory = (inputs.first ?? URL(fileURLWithPath: fileManager.currentDirectoryPath))
            .deletingLastPathComponent()

        let baseName: String
        if inputs.count == 1 {
            baseName = inputs[0].lastPathComponent
        } else {
            baseName = "Archive"
        }

        let cleanExt = ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
        return uniqueArchiveURL(in: directory, baseName: baseName, ext: cleanExt, fileManager: fileManager)
    }

    public static func uniqueArchiveURL(
        in directory: URL,
        baseName: String,
        ext: String,
        fileManager: FileManager = .default
    ) -> URL {
        var attempt = 1
        while true {
            let candidateBase = attempt == 1 ? baseName : "\(baseName) \(attempt)"
            let candidate = directory.appendingPathComponent("\(candidateBase).\(ext)")
            if !archiveSetExists(at: candidate, fileManager: fileManager) {
                return candidate
            }
            attempt += 1
        }
    }

    private static func archiveSetExists(at candidate: URL, fileManager: FileManager) -> Bool {
        let path = candidate.path
        return fileManager.fileExists(atPath: path)
            || fileManager.fileExists(atPath: path + ".cdr")
            || fileManager.fileExists(atPath: path + ".001")
            || fileManager.fileExists(atPath: path + ".aa")
    }

    /// Computes collision-safe destination directory for extraction:
    /// `<archive's dir>/<archive name minus extension>`, appending ` 2`, ` 3`... if already present.
    public static func extractOutputDirectoryURL(
        for archive: URL,
        knownExtensions: [String] = [],
        explicitParentDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        let parent = explicitParentDirectory ?? archive.deletingLastPathComponent()
        let base = strippedArchiveBaseName(archive.lastPathComponent, knownExtensions: knownExtensions)

        var attempt = 1
        while true {
            let folderName = attempt == 1 ? base : "\(base) \(attempt)"
            let candidate = parent.appendingPathComponent(folderName, isDirectory: true)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            attempt += 1
        }
    }

    /// Strips trailing `.001` volume numbers and longest known compound extension (e.g. `.tar.gz`).
    public static func strippedArchiveBaseName(_ fileName: String, knownExtensions: [String]) -> String {
        let withoutVolume = fileName.replacingOccurrences(
            of: #"\.\d{3}$"#,
            with: "",
            options: .regularExpression
        )
        let lower = withoutVolume.lowercased()
        let sortedExts = knownExtensions.sorted { $0.count > $1.count }
        for ext in sortedExts {
            let suffix = "." + ext.lowercased()
            if lower.hasSuffix(suffix), withoutVolume.count > suffix.count {
                return String(withoutVolume.dropLast(suffix.count))
            }
        }
        let fallback = (withoutVolume as NSString).deletingPathExtension
        return fallback.isEmpty ? withoutVolume : fallback
    }

    /// Returns the actual created archive file URL on disk (including `.001`, `.aa`, or `hdiutil`'s `.cdr` suffix),
    /// requiring a non-empty regular file (and, when `notOlderThan` is given, a fresh modification timestamp)
    /// so 0-byte or stale partial files from earlier runs are rejected.
    public static func resolveCreatedArchiveURL(
        forReportedPath path: String,
        notOlderThan minDate: Date? = nil,
        fileManager: FileManager = .default
    ) -> URL? {
        // Allow 1s slack for filesystem timestamp granularity
        let threshold = minDate?.addingTimeInterval(-1.0)
        for candidate in [path, path + ".cdr", path + ".001", path + ".aa"] {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: candidate, isDirectory: &isDir),
                  !isDir.boolValue,
                  let attrs = try? fileManager.attributesOfItem(atPath: candidate) else {
                continue
            }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            guard size > 0 else { continue }
            if let threshold {
                guard let mtime = attrs[.modificationDate] as? Date,
                      mtime >= threshold else {
                    continue
                }
            }
            return URL(fileURLWithPath: candidate)
        }
        return nil
    }

    /// Resolves the actual created artifact on disk for Finder reveal (handles `.001`, `.aa`, and `.cdr`),
    /// falling back to the parent directory only for Finder viewer display.
    public static func resolveRevealURL(forReportedPath path: String, fileManager: FileManager = .default) -> URL {
        if let createdFile = resolveCreatedArchiveURL(forReportedPath: path, fileManager: fileManager) {
            return createdFile
        }
        if fileManager.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return URL(fileURLWithPath: path).deletingLastPathComponent()
    }
}
