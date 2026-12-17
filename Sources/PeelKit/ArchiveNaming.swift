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

    /// Resolves the actual created artifact on disk for Finder reveal (handles `.001` and `.aa` split volumes).
    public static func resolveRevealURL(forReportedPath path: String, fileManager: FileManager = .default) -> URL {
        if fileManager.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        if fileManager.fileExists(atPath: path + ".001") {
            return URL(fileURLWithPath: path + ".001")
        }
        if fileManager.fileExists(atPath: path + ".aa") {
            return URL(fileURLWithPath: path + ".aa")
        }
        return URL(fileURLWithPath: path).deletingLastPathComponent()
    }
}
