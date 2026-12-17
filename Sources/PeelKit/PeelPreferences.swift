import AppKit
import Foundation
import UniformTypeIdentifiers

public enum DropActionPreference: String, CaseIterable, Identifiable, Sendable {
    case automatic = "automatic"
    case ask = "ask"
    case compress = "compress"
    case extract = "extract"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: return "Automatic (Compress files, Extract archives)"
        case .ask: return "Ask Every Time"
        case .compress: return "Always Compress"
        case .extract: return "Always Extract"
        }
    }
}

public final class PeelPreferences: ObservableObject {
    public static let shared = PeelPreferences()

    private enum Keys {
        static let defaultFormat = "peel.defaultFormat"
        static let defaultDropAction = "peel.defaultDropAction"
        static let deleteSourceAfterCompress = "peel.deleteSourceAfterCompress"
        static let chooseDestinationOnExtract = "peel.chooseDestinationOnExtract"
    }

    /// Explicit allowlist of pure archive extensions safe to claim as default handler
    /// (excludes disk images like .dmg/.iso/.img, installers like .pkg/.msi/.xip, executables like .exe, and .jar/.apk/.ipa).
    public static let defaultHandlerArchiveExtensions: [String] = [
        "7z", "001", "zip", "zipx", "rar",
        "tar", "gz", "tgz", "taz",
        "bz2", "tbz", "tbz2",
        "xz", "txz",
        "zst", "zstd", "tzst",
        "br", "brotli",
        "lz4", "tlz4",
        "lz", "lzip",
        "lrz", "lzma", "lzo", "zpaq",
        "cab", "cpio", "cpgz", "pax", "cpt", "lzh", "lha", "arj"
    ]

    public static let defaultHandlerAllowedUTIdentifiers: [String] = [
        "org.7-zip.7-zip-archive",
        "io.github.seanpvera.peel.multivolume",
        "public.zip-archive",
        "com.pkware.zip-archive",
        "com.winzip.zipx-archive",
        "com.rarlab.rar-archive",
        "public.tar-archive",
        "org.gnu.gnu-zip-archive",
        "org.gnu.gnu-zip-tar-archive",
        "public.bzip2-archive",
        "org.bzip.bzip2-archive",
        "org.bzip.bzip2-tar-archive",
        "org.tukaani.xz-archive",
        "org.tukaani.xz-tar-archive",
        "com.facebook.zstandard-archive",
        "org.brotli.brotli-archive",
        "org.lz4.lz4-archive",
        "org.nongnu.lzip-archive",
        "io.github.seanpvera.peel.lrzip-archive",
        "io.github.seanpvera.peel.lzma-archive",
        "io.github.seanpvera.peel.lzop-archive",
        "io.github.seanpvera.peel.zpaq-archive",
        "com.microsoft.cab",
        "io.github.seanpvera.peel.legacy-archive"
    ]

    private static let excludedDefaultUTIdentifiers: Set<String> = [
        "public.item",
        "public.folder",
        "public.data",
        "public.content",
        "public.archive",
        "public.disk-image",
        "public.iso-image",
        "com.apple.disk-image-udif",
        "com.apple.installer-package-archive",
        "com.apple.xar-archive",
        "com.apple.xip-archive",
        "com.apple.itunes.ipa",
        "com.google.android.package-archive",
        "com.sun.java-archive",
        "com.microsoft.windows-executable",
        "com.microsoft.msi-installer",
        "com.microsoft.wim-archive",
        "io.github.seanpvera.peel.disk-container",
        "io.github.seanpvera.peel.package-archive"
    ]

    private let defaults: UserDefaults

    @Published public var defaultFormat: String {
        didSet { defaults.set(defaultFormat, forKey: Keys.defaultFormat) }
    }

    @Published public var defaultDropAction: DropActionPreference {
        didSet { defaults.set(defaultDropAction.rawValue, forKey: Keys.defaultDropAction) }
    }

    @Published public var deleteSourceAfterCompress: Bool {
        didSet { defaults.set(deleteSourceAfterCompress, forKey: Keys.deleteSourceAfterCompress) }
    }

    @Published public var chooseDestinationOnExtract: Bool {
        didSet { defaults.set(chooseDestinationOnExtract, forKey: Keys.chooseDestinationOnExtract) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let savedFormat = defaults.string(forKey: Keys.defaultFormat) ?? "7z"
        self.defaultFormat = savedFormat.isEmpty ? "7z" : savedFormat

        if let rawAction = defaults.string(forKey: Keys.defaultDropAction),
           let parsed = DropActionPreference(rawValue: rawAction) {
            self.defaultDropAction = parsed
        } else {
            self.defaultDropAction = .automatic
        }

        self.deleteSourceAfterCompress = defaults.bool(forKey: Keys.deleteSourceAfterCompress)
        self.chooseDestinationOnExtract = defaults.bool(forKey: Keys.chooseDestinationOnExtract)
    }

    /// Moves source files to Trash via `NSWorkspace.shared.recycle` — NEVER `rm` or `removeItem`.
    public static func moveSourcesToTrash(_ urls: [URL]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.recycle(urls) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    /// Computes the safe allowlist of archive UTTypes to register when setting Peel as default archiver.
    public static func defaultArchiveContentTypes() -> Set<UTType> {
        var candidates: Set<UTType> = [.zip, .gzip, .bz2]

        for id in defaultHandlerAllowedUTIdentifiers {
            if let ut = UTType(id) {
                candidates.insert(ut)
            }
        }

        for ext in defaultHandlerArchiveExtensions {
            if let ut = UTType(filenameExtension: ext) {
                candidates.insert(ut)
            }
        }

        return candidates.filter { ut in
            if excludedDefaultUTIdentifiers.contains(ut.identifier) {
                return false
            }
            if ut.conforms(to: .diskImage) || ut.conforms(to: .executable) || ut.conforms(to: .application) {
                return false
            }
            if let installerPkg = UTType("com.apple.installer-package-archive"),
               ut.conforms(to: installerPkg) {
                return false
            }
            return true
        }
    }

    /// Registers Peel.app with Launch Services as the default handler for allowlisted archive UTTypes.
    public static func registerAsDefaultArchiveHandler(
        bundle: Bundle = .main
    ) async -> (registeredCount: Int, errors: [String]) {
        let appURL = bundle.bundleURL
        let contentTypes = defaultArchiveContentTypes()

        var okCount = 0
        var failures: [String] = []

        for ut in contentTypes {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: ut)
                okCount += 1
            } catch {
                failures.append("\(ut.identifier): \(error.localizedDescription)")
            }
        }

        return (okCount, failures)
    }
}
