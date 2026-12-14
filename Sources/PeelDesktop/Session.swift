import AppKit
import PeelCore
import UserNotifications

@MainActor
final class Session: ObservableObject {
    private struct Job {
        let urls: [URL]
        let action: DropAction
        let options: Options
        let trash: Bool
        let promptFirst: Bool
    }

    let engine: Engine
    let formats: [Format]
    let creation: [Format]
    @Published var format: Format
    @Published var defaultFormat: String {
        didSet {
            UserDefaults.standard.set(defaultFormat, forKey: "defaultFormat")
            if let selected = creation.first(where: { $0.name == defaultFormat }) { select(selected) }
        }
    }
    @Published var action: DropAction {
        didSet { UserDefaults.standard.set(action.rawValue, forKey: "action") }
    }
    @Published var trash: Bool {
        didSet { UserDefaults.standard.set(trash, forKey: "trash") }
    }
    @Published var targeted = false
    @Published var password = ""
    @Published var split = ""
    @Published var unit = SplitUnit.mb
    @Published private(set) var busy: String?
    @Published private(set) var lastOutput: URL?
    @Published private(set) var queueCount = 0
    private var queue: [Job] = []
    var openPreferences: () -> Void = {}

    init(engine: Engine, formats: [Format]) {
        self.engine = engine
        self.formats = formats
        let defaults = UserDefaults.standard
        let choices = formats.filter(\.canCreate)
        creation = choices
        let name = defaults.string(forKey: "defaultFormat") ?? "7z"
        let selected = choices.first { $0.name == name } ?? choices[0]
        defaultFormat = selected.name
        format = selected
        action = DropAction(rawValue: defaults.string(forKey: "action") ?? "") ?? .automatic
        trash = defaults.bool(forKey: "trash")
    }

    func select(_ choice: Format) {
        format = choice
        if !choice.supportsPassword { password = "" }
        if !choice.supportsSplit { split = "" }
    }

    func choose(promptFirst: Bool = false) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = !promptFirst
        panel.canChooseDirectories = !promptFirst
        panel.prompt = promptFirst ? "Extract with Password…" : "Open"
        if panel.runModal() == .OK { enqueue(panel.urls, promptFirst: promptFirst) }
    }

    func enqueue(_ urls: [URL], promptFirst: Bool = false) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        let options = Options(format: format, password: password, split: split, unit: unit)
        queue.append(Job(urls: files, action: promptFirst ? .extract : action, options: options,
                         trash: trash, promptFirst: promptFirst))
        queueCount = queue.count
        guard busy == nil else { return }
        busy = "Preparing…"
        Task {
            while !queue.isEmpty {
                let job = queue.removeFirst()
                queueCount = queue.count
                await handle(job)
            }
            busy = nil
        }
    }

    private func handle(_ job: Job) async {
        let engine = engine
        let urls = job.urls
        var action = job.action
        if action == .automatic {
            busy = "Checking format…"
            do {
                let archives = try await Task.detached { try urls.map(engine.isArchive) }.value
                action = archives.allSatisfy { $0 } ? .extract : .compress
            } catch { showError(error); return }
        }
        if action == .ask {
            let alert = NSAlert()
            alert.messageText = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items"
            alert.informativeText = "Compress this selection or extract each archive?"
            alert.addButton(withTitle: "Compress")
            alert.addButton(withTitle: "Extract")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            switch alert.runModal() {
            case .alertFirstButtonReturn: action = .compress
            case .alertSecondButtonReturn: action = .extract
            default: return
            }
        }
        if action == .extract {
            for url in urls {
                busy = "Extracting \(url.lastPathComponent)…"
                do {
                    if job.promptFirst {
                        guard let password = prompt(for: url) else { continue }
                        try await extract(url, password: password)
                    } else {
                        do {
                            try await extract(url, password: nil)
                        } catch let error as PeelError where error.needsPassword {
                            guard let password = prompt(for: url, reason: error.message) else { continue }
                            try await extract(url, password: password)
                        }
                    }
                } catch { showError(error) }
            }
        } else {
            busy = "Compressing \(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items")…"
            do {
                let output = try await Task.detached { try engine.compress(urls, options: job.options) }.value
                if password == job.options.password { password = "" }
                finished(output, title: "Archive created")
                if job.trash && trash {
                    busy = "Moving originals to Trash…"
                    try await recycle(urls)
                }
            } catch { showError(error) }
        }
    }

    private func extract(_ url: URL, password: String?) async throws {
        let engine = engine
        let output = try await Task.detached { try engine.extract(url, password: password) }.value
        finished(output, title: "Archive extracted")
    }

    private func recycle(_ urls: [URL]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.recycle(urls) { moved, error in
                if let error { continuation.resume(throwing: error) }
                else if moved.count != urls.count {
                    continuation.resume(throwing: PeelError("Some originals couldn’t be moved to Trash."))
                } else { continuation.resume() }
            }
        }
    }

    private func prompt(for url: URL, reason: String? = nil) -> String? {
        let alert = NSAlert()
        alert.messageText = "Password for \(url.lastPathComponent)"
        alert.informativeText = reason ?? "Enter the archive password to extract its contents."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "Password"
        alert.accessoryView = field
        alert.addButton(withTitle: "Extract")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }
        return field.stringValue
    }

    private func finished(_ url: URL, title: String) {
        lastOutput = url
        // A first-run permission banner may remain unanswered indefinitely.
        // Never keep the queue, progress indicator, or source handling waiting for it.
        Task { await notify(url, title: title) }
    }

    private func notify(_ url: URL, title: String) async {
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert]) else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = url.path
            content.userInfo = ["path": url.path]
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        } catch {
            NSLog("peel notification unavailable: %@", error.localizedDescription)
        }
    }
}

@MainActor
func showError(_ error: Error) {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "peel couldn’t finish"
    alert.informativeText = error.localizedDescription
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
}
