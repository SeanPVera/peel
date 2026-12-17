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

    func handleIncomingURLs(_ rawURLs: [URL]) {
        let urls = rawURLs.map { $0.standardizedFileURL }
        guard !urls.isEmpty else { return }

        guard let runner else {
            presentErrorAlert(cliErrorLine: startupError ?? PeelCLIError.binaryNotFound.cliMessage)
            return
        }

        if isBusy {
            NSSound.beep()
            return
        }

        Task {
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
                await runExtractFlow(
                    archives: inspections.map(\.url),
                    inspectionsByURL: Dictionary(uniqueKeysWithValues: inspections.map { ($0.url, $0) }),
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
            // .002 ... .999 when .001 is also dropped
            if let range = name.range(of: #"\.\d{3}$"#, options: .regularExpression) {
                let suffix = String(name[range])
                if suffix != ".001" {
                    let leadName = String(name[..<range.lowerBound]) + ".001"
                    let leadPath = url.deletingLastPathComponent().appendingPathComponent(leadName).path
                    if paths.contains(leadPath) { return false }
                }
            }
            // .z01, .z02... when .zip is also dropped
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

        isBusy = true
        lastCompletedURL = nil
        statusHeadline = "Compressing to \(outputURL.lastPathComponent)…"
        startOutputSizePolling(targetURL: outputURL)

        defer {
            stopOutputSizePolling()
            isBusy = false
            statusHeadline = ""
        }

        do {
            let finalURL = try await runner.compress(
                inputs: inputs,
                output: outputURL,
                format: fmtInfo.name,
                password: effectivePassword,
                split: splitFlag
            )

            // Optional opt-in trash of source items — ONLY via NSWorkspace.recycle, never rm
            if preferences.deleteSourceAfterCompress,
               FileManager.default.fileExists(atPath: finalURL.path) {
                do {
                    try await PeelPreferences.moveSourcesToTrash(inputs)
                } catch {
                    presentFriendlyValidationAlert(
                        message: "Archive created at \(finalURL.lastPathComponent), but moving source files to Trash failed: \(error.localizedDescription)"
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

        isBusy = true
        lastCompletedURL = nil
        defer {
            stopOutputSizePolling()
            isBusy = false
            statusHeadline = ""
        }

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
                // Error already displayed or user cancelled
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
        // First attempt without password
        do {
            return try await runner.extract(
                archive: archive,
                outputDir: destinationDir,
                password: nil,
                inspection: inspection
            )
        } catch PeelCLIError.passwordRequired {
            // Prompt user for password and retry with `-p`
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

    // MARK: - Live Output Size Polling (Bonus Progress Detail)

    private func startOutputSizePolling(targetURL: URL) {
        stopOutputSizePolling()
        activeByteSizeText = nil
        sizePollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            let bytes = Self.measureCurrentBytes(at: targetURL)
            Task { @MainActor in
                if bytes > 0 {
                    self.activeByteSizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                }
            }
        }
    }

    private func stopOutputSizePolling() {
        sizePollTimer?.invalidate()
        sizePollTimer = nil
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
        // Check `.001` volumes if splitting
        let part1 = url.path + ".001"
        if fm.fileExists(atPath: part1) {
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
        // Verbatim stderr line starting with `Error: ` per CLI contract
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
