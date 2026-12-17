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

    /// Registers Peel.app with Launch Services as the default handler for declared archive UTTypes.
    public static func registerAsDefaultArchiveHandler(
        bundle: Bundle = .main,
        extensions: [String]
    ) async -> (registeredCount: Int, errors: [String]) {
        let appURL = bundle.bundleURL
        var contentTypes: Set<UTType> = [
            .zip,
            .gzip,
            .bz2,
            .archive
        ]

        // Collect UTTypes from Info.plist CFBundleDocumentTypes (excluding generic drop types)
        let ignoredTypes: Set<String> = ["public.item", "public.folder", "public.data", "public.content"]
        if let docTypes = bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] {
            for doc in docTypes {
                if let itemTypes = doc["LSItemContentTypes"] as? [String] {
                    for identifier in itemTypes where !ignoredTypes.contains(identifier) {
                        if let ut = UTType(identifier) {
                            contentTypes.insert(ut)
                        }
                    }
                }
            }
        }

        // Also resolve UTTypes by filename extension for all archive extensions
        for ext in extensions {
            let leafExt = ext.components(separatedBy: ".").last ?? ext
            if let ut = UTType(filenameExtension: leafExt),
               !ignoredTypes.contains(ut.identifier) {
                contentTypes.insert(ut)
            }
        }

        // Remove abstract `public.archive` if specific types exist so we bind concrete types cleanly
        contentTypes.remove(.archive)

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
