import Foundation

public struct PeelFormatInfo: Identifiable, Hashable, Sendable {
    public let name: String
    public let extensions: [String]
    public let canCreate: Bool

    public var id: String { name }

    public init(name: String, extensions: [String], canCreate: Bool) {
        self.name = name
        self.extensions = extensions
        self.canCreate = canCreate
    }

    public var primaryExtension: String {
        extensions.first ?? name
    }

    public var displayLabel: String {
        switch name {
        case "7z": return "7Z"
        case "zip": return "ZIP"
        case "tar": return "TAR"
        case "tar.gz": return "TAR.GZ"
        case "tar.bz2": return "TAR.BZ2"
        case "tar.xz": return "TAR.XZ"
        case "tar.zst": return "TAR.ZST"
        case "tar.lz4": return "TAR.LZ4"
        case "gzip": return "GZIP (.gz)"
        case "bzip2": return "BZIP2 (.bz2)"
        case "xz": return "XZ (.xz)"
        case "zstd": return "ZSTD (.zst)"
        case "brotli": return "Brotli (.br)"
        case "lz4": return "LZ4 (.lz4)"
        case "lzip": return "LZIP (.lz)"
        case "lrzip": return "LRZIP (.lrz)"
        case "dmg": return "DMG"
        case "iso": return "ISO"
        case "wim": return "WIM"
        default: return name.uppercased()
        }
    }

    public var badgeText: String {
        switch name {
        case "gzip": return "GZ"
        case "bzip2": return "BZ2"
        case "zstd": return "ZST"
        case "brotli": return "BR"
        case "lzip": return "LZ"
        case "lrzip": return "LRZ"
        default: return name.uppercased()
        }
    }

    /// Only 7z and zip apply `-p` during creation in `peel.swift`.
    public var supportsPasswordOnCreate: Bool {
        name == "7z" || name == "zip"
    }

    public var passwordSchemeHint: String {
        switch name {
        case "7z":
            return "7z uses AES-256 with encrypted headers (-mhe=on)"
        case "zip":
            return "ZIP uses legacy Zip 2.0 / ZipCrypto"
        default:
            return "Password encryption only applies to 7z (AES-256) and ZIP (ZipCrypto)"
        }
    }

    public static let encryptedExtractFormats: Set<String> = [
        "7z", "zip", "zipx", "rar", "wim", "dmg", "cab", "arj", "zpaq"
    ]
}

public struct FormatCatalog: Sendable {
    public let createFormats: [PeelFormatInfo]
    public let extractOnlyFormats: [PeelFormatInfo]

    public var allFormats: [PeelFormatInfo] {
        createFormats + extractOnlyFormats
    }

    public var allExtensions: [String] {
        allFormats.flatMap(\.extensions)
    }

    /// Preferred UI ordering matching Keka & spec (7z default first).
    private static let preferredCreateOrder: [String] = [
        "7z", "zip", "tar",
        "tar.gz", "tar.bz2", "tar.xz", "tar.zst", "tar.lz4",
        "gzip", "bzip2", "xz", "zstd", "brotli", "lz4", "lzip", "lrzip",
        "dmg", "iso", "wim"
    ]

    public init(createFormats: [PeelFormatInfo], extractOnlyFormats: [PeelFormatInfo]) {
        self.createFormats = createFormats.sorted { a, b in
            let ia = Self.preferredCreateOrder.firstIndex(of: a.name) ?? Int.max
            let ib = Self.preferredCreateOrder.firstIndex(of: b.name) ?? Int.max
            if ia != ib { return ia < ib }
            return a.name < b.name
        }
        self.extractOnlyFormats = extractOnlyFormats
    }

    public func format(named name: String) -> PeelFormatInfo? {
        allFormats.first { $0.name == name }
    }

    /// Detect format by longest matching extension from the catalog.
    public func detectFormat(forFileName fileName: String) -> PeelFormatInfo? {
        let lower = fileName.lowercased()
        var best: (PeelFormatInfo, Int)?
        for fmt in allFormats {
            for ext in fmt.extensions where lower.hasSuffix("." + ext) || lower == ext {
                if best == nil || ext.count > best!.1 {
                    best = (fmt, ext.count)
                }
            }
        }
        return best?.0
    }

    /// Parses stdout of `peel formats`.
    public static func parse(_ output: String) -> FormatCatalog {
        enum Section { case none, create, extractOnly }
        var section: Section = .none
        var create: [PeelFormatInfo] = []
        var extractOnly: [PeelFormatInfo] = []

        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed == "Create:" {
                section = .create
                continue
            }
            if trimmed == "Extract-only:" {
                section = .extractOnly
                continue
            }
            let parts = trimmed.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            let exts = parts[1]
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            switch section {
            case .create:
                create.append(PeelFormatInfo(name: name, extensions: exts, canCreate: true))
            case .extractOnly:
                extractOnly.append(PeelFormatInfo(name: name, extensions: exts, canCreate: false))
            case .none:
                break
            }
        }

        // Ensure tar.lz4 is available if peel supports it even when omitted from summary help
        if !create.isEmpty {
            return FormatCatalog(createFormats: create, extractOnlyFormats: extractOnly)
        }
        return fallback
    }

    /// Fallback matching `peel` v0.2.0 in case catalog is needed synchronously before async load completes.
    public static let fallback = FormatCatalog(
        createFormats: [
            PeelFormatInfo(name: "7z", extensions: ["7z"], canCreate: true),
            PeelFormatInfo(name: "zip", extensions: ["zip"], canCreate: true),
            PeelFormatInfo(name: "tar", extensions: ["tar"], canCreate: true),
            PeelFormatInfo(name: "tar.gz", extensions: ["tar.gz", "tgz", "taz"], canCreate: true),
            PeelFormatInfo(name: "tar.bz2", extensions: ["tar.bz2", "tbz2", "tbz"], canCreate: true),
            PeelFormatInfo(name: "tar.xz", extensions: ["tar.xz", "txz"], canCreate: true),
            PeelFormatInfo(name: "tar.zst", extensions: ["tar.zst", "tzst"], canCreate: true),
            PeelFormatInfo(name: "gzip", extensions: ["gz"], canCreate: true),
            PeelFormatInfo(name: "bzip2", extensions: ["bz2"], canCreate: true),
            PeelFormatInfo(name: "xz", extensions: ["xz"], canCreate: true),
            PeelFormatInfo(name: "zstd", extensions: ["zst", "zstd"], canCreate: true),
            PeelFormatInfo(name: "brotli", extensions: ["br", "bro", "brotli"], canCreate: true),
            PeelFormatInfo(name: "lz4", extensions: ["lz4"], canCreate: true),
            PeelFormatInfo(name: "lzip", extensions: ["lz", "lzip", "plz"], canCreate: true),
            PeelFormatInfo(name: "lrzip", extensions: ["lrz"], canCreate: true),
            PeelFormatInfo(name: "dmg", extensions: ["dmg"], canCreate: true),
            PeelFormatInfo(name: "iso", extensions: ["iso", "cdr"], canCreate: true),
            PeelFormatInfo(name: "wim", extensions: ["wim", "swm"], canCreate: true)
        ],
        extractOnlyFormats: [
            PeelFormatInfo(name: "rar", extensions: ["rar", "rev"], canCreate: false),
            PeelFormatInfo(name: "zipx", extensions: ["zipx"], canCreate: false)
        ]
    )
}

public enum SplitUnit: String, CaseIterable, Identifiable, Sendable {
    case kb = "KB"
    case mb = "MB"
    case gb = "GB"

    public var id: String { rawValue }

    public var cliSuffix: String {
        switch self {
        case .kb: return "k"
        case .mb: return "m"
        case .gb: return "g"
        }
    }

    /// Matches `parseSplitSize` in `peel.swift` (k=1_000, m=1_000_000, g=1_000_000_000).
    public var decimalMultiplier: Int64 {
        switch self {
        case .kb: return 1_000
        case .mb: return 1_000_000
        case .gb: return 1_000_000_000
        }
    }
}

public enum SplitValidationError: LocalizedError, Equatable {
    case invalidNumber
    case zipTooSmall

    public var errorDescription: String? {
        switch self {
        case .invalidNumber:
            return "Enter a whole number greater than zero for the split volume size."
        case .zipTooSmall:
            return "ZIP split volumes must be at least 64 KB (enter 66 KB or larger — Info-ZIP requires ≥ 65,536 bytes)."
        }
    }
}

public enum SplitSizeValidator {
    /// Returns nil when splitText is blank (no splitting), or the validated CLI flag (e.g. "100k", "10m", "1g").
    public static func validate(valueText: String, unit: SplitUnit, formatName: String) throws -> String? {
        let trimmed = valueText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }

        guard let value = Int64(trimmed), value > 0 else {
            throw SplitValidationError.invalidNumber
        }

        let (bytes, overflow) = value.multipliedReportingOverflow(by: unit.decimalMultiplier)
        if overflow {
            throw SplitValidationError.invalidNumber
        }

        if formatName == "zip" && bytes < 65_536 {
            throw SplitValidationError.zipTooSmall
        }

        return "\(value)\(unit.cliSuffix)"
    }
}

public struct PeelFileInspection: Sendable {
    public let url: URL
    public let isDirectory: Bool
    public let rawFormatLine: String
    public let detectedFormat: String?
    public let engines: [String]

    public init(
        url: URL,
        isDirectory: Bool,
        rawFormatLine: String,
        detectedFormat: String?,
        engines: [String]
    ) {
        self.url = url
        self.isDirectory = isDirectory
        self.rawFormatLine = rawFormatLine
        self.detectedFormat = detectedFormat
        self.engines = engines
    }

    public var isArchive: Bool {
        !isDirectory && detectedFormat != nil
    }
}
