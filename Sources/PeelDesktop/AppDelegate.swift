import SwiftUI
import AppKit
import UserNotifications
import PeelCore

final class DropWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var session: Session?
    private var window: DropWindow?
    private var preferences: NSWindow?
    private var pending = [[URL]]()

    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        buildMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                guard let binary = Bundle.main.url(forResource: "peel", withExtension: nil) else {
                    throw PeelError("Missing Contents/Resources/peel. Open the complete peel.app bundle.")
                }
                let engine = Engine(binary: binary)
                let formats = try await Task.detached { try engine.formats() }.value
                let model = Session(engine: engine, formats: formats)
                session = model
                model.openPreferences = { [weak delegate = self] in delegate?.settings() }
                makeWindow(model)
                show()
                for selection in pending { model.enqueue(selection) }
                pending.removeAll()
            } catch {
                showError(error)
                NSApp.terminate(nil)
            }
        }
    }

    // Finder and the Dock can deliver this before didFinishLaunching or after ⌘W.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let session { session.enqueue(urls) }
        else { pending.append(urls) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if session?.busy != nil {
            showError(PeelError("Wait for the current jobs to finish before quitting. You can close the window with ⌘W."))
            return .terminateCancel
        }
        return .terminateNow
    }

    private func makeWindow(_ model: Session) {
        let host = NSHostingView(rootView: DropView(session: model, close: { [weak self] in self?.window?.close() }))
        let panel = DropWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                               styleMask: [.borderless], backing: .buffered, defer: false)
        panel.title = "peel"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = host
        panel.center()
        panel.setFrameAutosaveName("peel.drop")
        window = panel
    }

    @objc private func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func settings() {
        guard let session else { return }
        if preferences == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: Preferences(session: session)))
            panel.styleMask = [.titled, .closable]
            panel.title = "peel Settings"
            panel.level = .floating
            panel.isReleasedWhenClosed = false
            panel.center()
            preferences = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        preferences?.makeKeyAndOrderFront(nil)
    }

    @objc private func choose() { session?.choose() }
    @objc private func unlock() { session?.choose(promptFirst: true) }
    @objc private func closeWindow() { NSApp.keyWindow?.close() }

    private func buildMenu() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            item.submenu = NSMenu(title: title)
            bar.addItem(item)
            return item.submenu!
        }
        let app = menu("peel")
        app.addItem(withTitle: "About peel", action: #selector(NSApp.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide peel", action: #selector(NSApp.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit peel", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        file.addItem(withTitle: "Choose Files…", action: #selector(choose), keyEquivalent: "o").target = self
        file.addItem(withTitle: "Extract with Password…", action: #selector(unlock), keyEquivalent: "O").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "Show Drop Window", action: #selector(show), keyEquivalent: "1").target = self
        file.addItem(withTitle: "Close Window", action: #selector(closeWindow), keyEquivalent: "w").target = self
        let edit = menu("Edit")
        for (title, key) in [("Undo","z"), ("Redo","Z"), ("Cut","x"), ("Copy","c"), ("Paste","v"), ("Select All","a")] {
            let name = title == "Select All" ? "selectAll" : title.lowercased()
            edit.addItem(withTitle: title, action: NSSelectorFromString(name + ":"), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let path = response.notification.request.content.userInfo["path"] as? String else { return }
        await MainActor.run {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }
}

@main
enum PeelApplication {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
