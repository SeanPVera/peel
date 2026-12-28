import AppKit
import Foundation
import PeelKit
import UserNotifications

@MainActor
final class AppViewModel: ObservableObject {
    @Published var catalog: FormatCatalog = .fallback
    @Published var selectedFormat: String
    @Published var password: String = ""
    @Published var splitValue: String = ""
    @Published var splitUnit: SplitUnit = .mb
    @Published var isFloatingPinned: Bool = true {
        didSet { onFloatingPinChanged?(isFloatingPinned) }
    }

    @Published var isBusy: Bool = false
    @Published var isDropTargeted: Bool = false
    @Published var statusHeadline: String = ""
    @Published var activeByteSizeText: String? = nil
    @Published var lastCompletedURL: URL? = nil
    @Published var inlineValidationWarning: String? = nil
    @Published var engineVersion: String = ""
    @Published var defaultAppStatus: String? = nil
    @Published var isRegisteringDefault: Bool = false

    let preferences: PeelPreferences
    private(set) var runner: PeelRunner?
    private var startupError: String?
    private var sizePollTimer: Timer?
    private var isMeasuringSize: Bool = false
    private var pollGeneration: UInt64 = 0

    var onFloatingPinChanged: ((Bool) -> Void)?

    init(preferences: PeelPreferences = .shared) {
        self.preferences = preferences
        self.selectedFormat = preferences.defaultFormat

        do {
            self.runner = try PeelRunner()
        } catch let err as PeelCLIError {
            self.startupError = err.cliMessage
        } catch {
            self.startupError = "Error: \(error.localizedDescription)"
        }

        Task {
            await loadEngineMetadata()
        }
    }

    var currentFormatInfo: PeelFormatInfo {
        catalog.format(named: selectedFormat)
            ?? PeelFormatInfo(name: selectedFormat, extensions: [selectedFormat], canCreate: true)
    }

    var sealPasswordText: String {
        if currentFormatInfo.supportsPasswordOnCreate && !password.isEmpty {
            return "Password set"
        }
        return "No password"
    }

    var sealSplitText: String {
        let trimmed = splitValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Single volume" }
        return "Split \(trimmed) \(splitUnit.rawValue)"
    }

    var passwordNote: String {
        if currentFormatInfo.supportsPasswordOnCreate {
            return currentFormatInfo.name == "7z"
                ? "AES-256, headers encrypted"
                : "ZIP password uses legacy ZipCrypto"
        }
        return "Passwords apply to 7Z and ZIP"
    }

    func revalidateSplitInput() {
        do {
            _ = try SplitSizeValidator.validate(
                valueText: splitValue,
                unit: splitUnit,
                formatName: selectedFormat
            )
            inlineValidationWarning = nil
        } catch {
            inlineValidationWarning = error.localizedDescription
        }
    }

    func syncDefaultFormatFromPreferences() {
        selectedFormat = preferences.defaultFormat
        revalidateSplitInput()
    }

    private func loadEngineMetadata() async {
        guard let runner else { return }
        if let ver = try? await runner.version() {
            engineVersion = ver
        }
        if let loadedCatalog = try? await runner.formats() {
            catalog = loadedCatalog
            if catalog.format(named: selectedFormat) == nil,
               let first = catalog.createFormats.first {
                selectedFormat = first.name
            }
        }
    }

    // MARK: - Unified Drop & Open Entry Point

    /// Deduplicates standardized file URLs while preserving input order.
    nonisolated static func deduplicateURLs(_ rawURLs: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        result.reserveCapacity(rawURLs.count)
        for raw in rawURLs {
            let std = raw.standardizedFileURL
            if seen.insert(std.path).inserted {
                result.append(std)
            }
        }
        return result
    }

    func handleIncomingURLs(_ rawURLs: [URL]) {
        let urls = Self.deduplicateURLs(rawURLs)
        guard !urls.isEmpty else { return }

        guard let runner else {
            presentErrorAlert(cliErrorLine: startupError ?? PeelCLIError.binaryNotFound.cliMessage)
            return
        }

        if isBusy {
            NSSound.beep()
            return
        }

        // Claim busy state synchronously before launching async inspection / modal prompts
        // so concurrent drops or Dock opens cannot race.
        isBusy = true
        statusHeadline = "Inspecting items…"

        Task {
            defer {
                stopOutputSizePolling()
                isBusy = false
                statusHeadline = ""
            }
            await processIncomingURLs(urls, runner: runner)
        }
    }

    private func processIncomingURLs(_ urls: [URL], runner: PeelRunner) async {
        let mode = preferences.defaultDropAction

        switch mode {
        case .compress:
            await runCompressFlow(inputs: urls, runner: runner)

        case .extract:
            let deduped = filterRedundantVolumeSiblings(urls)
            await runExtractFlow(archives: deduped, runner: runner)

        case .ask:
            guard let chosen = promptCompressOrExtract(for: urls) else { return }
            switch chosen {
            case .compress:
                await runCompressFlow(inputs: urls, runner: runner)
            case .extract:
                let deduped = filterRedundantVolumeSiblings(urls)
                await runExtractFlow(archives: deduped, runner: runner)
            }

        case .automatic:
            let deduped = filterRedundantVolumeSiblings(urls)
            var inspections: [PeelFileInspection] = []
            for url in deduped {
                do {
                    let info = try await runner.inspect(url, catalog: catalog)
                    inspections.append(info)
                } catch let err as PeelCLIError {
                    presentErrorAlert(cliErrorLine: err.cliMessage)
                    return
                } catch {
                    presentErrorAlert(cliErrorLine: "Error: \(error.localizedDescription)")
                    return
                }
            }

            let allArchives = !inspections.isEmpty && inspections.allSatisfy(\.isArchive)
            if allArchives {
                let map = Dictionary(
                    inspections.map { ($0.url, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                await runExtractFlow(
                    archives: inspections.map(\.url),
                    inspectionsByURL: map,
                    runner: runner
                )
            } else {
                await runCompressFlow(inputs: urls, runner: runner)
            }
        }
    }

    /// If a user drags all parts of a multi-volume set together (e.g. foo.7z.001 + foo.7z.002),
    /// keep only the lead volume (`.001` or `.zip`) so `peel x` extracts the set once.
    private func filterRedundantVolumeSiblings(_ urls: [URL]) -> [URL] {
        let paths = Set(urls.map(\.path))
        return urls.filter { url in
            let name = url.lastPathComponent
            if let range = name.range(of: #"\.\d{3}$"#, options: .regularExpression) {
                let suffix = String(name[range])
                if suffix != ".001" {
                    let leadName = String(name[..<range.lowerBound]) + ".001"
                    let leadPath = url.deletingLastPathComponent().appendingPathComponent(leadName).path
                    if paths.contains(leadPath) { return false }
                }
            }
            if let range = name.range(of: #"\.z\d{2,}$"#, options: [.regularExpression, .caseInsensitive]) {
                let leadName = String(name[..<range.lowerBound]) + ".zip"
                let leadPath = url.deletingLastPathComponent().appendingPathComponent(leadName).path
                if paths.contains(leadPath) { return false }
            }
            return true
        }
    }

    // MARK: - Compress Flow

    private func runCompressFlow(inputs: [URL], runner: PeelRunner) async {
        // Validate split size in UI before invoking CLI
        let splitFlag: String?
        do {
            splitFlag = try SplitSizeValidator.validate(
                valueText: splitValue,
                unit: splitUnit,
                formatName: selectedFormat
            )
            inlineValidationWarning = nil
        } catch {
            inlineValidationWarning = error.localizedDescription
            presentFriendlyValidationAlert(message: error.localizedDescription)
            return
        }

        let fmtInfo = currentFormatInfo
        let outputURL = ArchiveNaming.compressOutputURL(
            for: inputs,
            formatExtension: fmtInfo.primaryExtension
        )
        let effectivePassword: String? = (fmtInfo.supportsPasswordOnCreate && !password.isEmpty) ? password : nil

        lastCompletedURL = nil
        statusHeadline = "Compressing to \(outputURL.lastPathComponent)…"
        let compressStartedAt = Date()
        startOutputSizePolling(targetURL: outputURL)
        defer { stopOutputSizePolling() }

        do {
            let finalURL = try await runner.compress(
                inputs: inputs,
                output: outputURL,
                format: fmtInfo.name,
                password: effectivePassword,
                split: splitFlag
            )

            // Optional opt-in trash of source items — ONLY via NSWorkspace.recycle, never rm,
            // and ONLY after verifying a fresh, non-empty output archive file exists.
            if preferences.deleteSourceAfterCompress,
               let verifiedArchive = ArchiveNaming.resolveCreatedArchiveURL(
                   forReportedPath: outputURL.path,
                   notOlderThan: compressStartedAt
               ),
               !inputs.map(\.standardizedFileURL).contains(verifiedArchive.standardizedFileURL) {
                do {
                    try await PeelPreferences.moveSourcesToTrash(inputs)
                } catch {
                    presentFriendlyValidationAlert(
                        message: "Archive created at \(verifiedArchive.lastPathComponent), but moving source files to Trash failed: \(error.localizedDescription)"
                    )
                }
            }

            lastCompletedURL = finalURL
            NotificationManager.shared.postSuccessNotification(
                title: "Compression Complete",
                outputURL: finalURL
            )
        } catch let err as PeelCLIError {
            presentErrorAlert(cliErrorLine: err.cliMessage)
        } catch {
            presentErrorAlert(cliErrorLine: "Error: \(error.localizedDescription)")
        }
    }

    // MARK: - Extract Flow

    private func runExtractFlow(
        archives: [URL],
        inspectionsByURL: [URL: PeelFileInspection] = [:],
        runner: PeelRunner
    ) async {
        var explicitParent: URL? = nil
        if preferences.chooseDestinationOnExtract {
            guard let chosen = promptExtractDestinationFolder(near: archives.first) else {
                return
            }
            explicitParent = chosen
        }

        lastCompletedURL = nil
        defer { stopOutputSizePolling() }

        for archive in archives {
            statusHeadline = "Extracting \(archive.lastPathComponent)…"
            let inspection: PeelFileInspection?
            if let existing = inspectionsByURL[archive] {
                inspection = existing
            } else {
                inspection = try? await runner.inspect(archive, catalog: catalog)
            }

            let destinationDir = ArchiveNaming.extractOutputDirectoryURL(
                for: archive,
                knownExtensions: catalog.allExtensions,
                explicitParentDirectory: explicitParent
            )
            startOutputSizePolling(targetURL: destinationDir)

            let successURL = await extractSingleArchiveWithPasswordRetry(
                archive: archive,
                destinationDir: destinationDir,
                inspection: inspection,
                runner: runner
            )
            stopOutputSizePolling()

            if let successURL {
                lastCompletedURL = successURL
                NotificationManager.shared.postSuccessNotification(
                    title: "Extraction Complete",
                    outputURL: successURL
                )
            } else {
                break
            }
        }
    }

    private func extractSingleArchiveWithPasswordRetry(
        archive: URL,
        destinationDir: URL,
        inspection: PeelFileInspection?,
        runner: PeelRunner
    ) async -> URL? {
        do {
            return try await runner.extract(
                archive: archive,
                outputDir: destinationDir,
                password: nil,
                inspection: inspection
            )
        } catch PeelCLIError.passwordRequired {
            while true {
                guard let enteredPassword = promptArchivePassword(for: archive) else {
                    return nil
                }
                do {
                    return try await runner.extract(
                        archive: archive,
                        outputDir: destinationDir,
                        password: enteredPassword,
                        inspection: inspection
                    )
                } catch let retryErr as PeelCLIError {
                    let retryChoice = presentWrongPasswordErrorAlert(
                        archiveName: archive.lastPathComponent,
                        cliErrorLine: retryErr.cliMessage
                    )
                    if !retryChoice {
                        return nil
                    }
                } catch {
                    presentErrorAlert(cliErrorLine: "Error: \(error.localizedDescription)")
                    return nil
                }
            }
        } catch let err as PeelCLIError {
            presentErrorAlert(cliErrorLine: err.cliMessage)
            return nil
        } catch {
            presentErrorAlert(cliErrorLine: "Error: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Off-Main-Thread Output Size Polling

    private func startOutputSizePolling(targetURL: URL) {
        stopOutputSizePolling()
        let generation = pollGeneration
        sizePollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.isBusy,
                      !self.isMeasuringSize,
                      self.pollGeneration == generation else {
                    return
                }
                self.isMeasuringSize = true
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    let bytes = Self.measureCurrentBytes(at: targetURL)
                    Task { @MainActor [weak self] in
                        guard let self, self.pollGeneration == generation else { return }
                        self.isMeasuringSize = false
                        guard self.isBusy else { return }
                        if bytes > 0 {
                            self.activeByteSizeText = ByteCountFormatter.string(
                                fromByteCount: bytes,
                                countStyle: .file
                            )
                        }
                    }
                }
            }
        }
    }

    private func stopOutputSizePolling() {
        pollGeneration &+= 1
        sizePollTimer?.invalidate()
        sizePollTimer = nil
        isMeasuringSize = false
        activeByteSizeText = nil
    }

    nonisolated private static func measureCurrentBytes(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
            if !isDir.boolValue {
                return (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            }
            var total: Int64 = 0
            if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let fileURL as URL in enumerator {
                    total += Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                }
            }
            return total
        }
        if fm.fileExists(atPath: url.path + ".cdr") {
            return (try? fm.attributesOfItem(atPath: url.path + ".cdr")[.size] as? Int64) ?? 0
        }
        if fm.fileExists(atPath: url.path + ".001") || fm.fileExists(atPath: url.path + ".aa") {
            let parent = url.deletingLastPathComponent()
            let prefix = url.lastPathComponent + "."
            let siblings = (try? fm.contentsOfDirectory(atPath: parent.path)) ?? []
            var total: Int64 = 0
            for name in siblings where name.hasPrefix(prefix) {
                let p = parent.appendingPathComponent(name).path
                total += (try? fm.attributesOfItem(atPath: p)[.size] as? Int64) ?? 0
            }
            return total
        }
        return 0
    }

    // MARK: - Modal Prompts & Alerts (Work Even With Main Window Closed)

    private enum ChosenOperation { case compress, extract }

    private func promptCompressOrExtract(for urls: [URL]) -> ChosenOperation? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        if urls.count == 1 {
            alert.messageText = "What would you like to do with “\(urls[0].lastPathComponent)”?"
        } else {
            alert.messageText = "What would you like to do with \(urls.count) items?"
        }
        alert.informativeText = "Choose Compress to create a \(currentFormatInfo.displayLabel) archive, or Extract to unpack."
        alert.addButton(withTitle: "Compress")
        alert.addButton(withTitle: "Extract")
        alert.addButton(withTitle: "Cancel")

        let resp = alert.runModal()
        switch resp {
        case .alertFirstButtonReturn: return .compress
        case .alertSecondButtonReturn: return .extract
        default: return nil
        }
    }

    private func promptExtractDestinationFolder(near sampleURL: URL?) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Choose Extraction Destination"
        panel.prompt = "Extract Here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let dir = sampleURL?.deletingLastPathComponent() {
            panel.directoryURL = dir
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func promptArchivePassword(for archive: URL) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Password Required"
        alert.informativeText = "Enter the password to extract “\(archive.lastPathComponent)”:"
        alert.addButton(withTitle: "Extract")
        alert.addButton(withTitle: "Cancel")

        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.placeholderString = "Archive password"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else {
            return nil
        }
        return input.stringValue
    }

    /// Surfaces the verbatim CLI stderr line on wrong password and allows optional retry.
    private func presentWrongPasswordErrorAlert(archiveName: String, cliErrorLine: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Could Not Extract “\(archiveName)”"
        alert.informativeText = cliErrorLine
        alert.addButton(withTitle: "Try Again…")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func presentErrorAlert(cliErrorLine: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Operation Failed"
        alert.informativeText = cliErrorLine
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func presentFriendlyValidationAlert(message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Invalid Archive Options"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    func revealInFinder(_ url: URL) {
        let target = ArchiveNaming.resolveRevealURL(forReportedPath: url.path)
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }
}
