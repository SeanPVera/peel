import AppKit
import PeelKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewModel: AppViewModel!
    private var dropWindow: FloatingDropWindow?
    private var mainWindow: NSWindow?
    private var preferencesController: PreferencesWindowController!
    private var pendingOpenedURLs: [URL] = []
    private var didFinishLaunching = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        viewModel = AppViewModel()
        preferencesController = PreferencesWindowController(viewModel: viewModel)
        buildMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        didFinishLaunching = true
        NotificationManager.shared.configureIfAvailable()

        // Headless launch verification flag for automated smoke checks
        if CommandLine.arguments.contains("--smoke-check") {
            Task {
                if let ver = try? await viewModel.runner?.version() {
                    print(ver)
                    exit(0)
                } else {
                    exit(1)
                }
            }
            return
        }

        setupFloatingDropWindow()
        setupMainWindow()

        // If launched specifically by opening/dropping files, process them immediately;
        // otherwise present the main window. The drop window stays available from the toolbar.
        if !pendingOpenedURLs.isEmpty {
            let queued = pendingOpenedURLs
            pendingOpenedURLs.removeAll()
            showMainWindow()
            viewModel.handleIncomingURLs(queued)
        } else {
            showMainWindow()
        }
    }

    /// Dock icon drag-and-drop and Launch Services file opens (works even when all windows are closed).
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if didFinishLaunching {
            viewModel.handleIncomingURLs(urls)
        } else {
            pendingOpenedURLs.append(contentsOf: urls)
        }
    }

    /// Keep running in the Dock when the floating drop window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Re-open the floating drop window when clicking the Dock icon while closed.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    // MARK: - Window Actions

    private func setupFloatingDropWindow() {
        let rootView = FloatingDropView(
            viewModel: viewModel,
            onChooseFiles: { [weak self] in
                self?.chooseFilesFromOpenPanel()
            },
            onOpenMainWindow: { [weak self] in
                self?.showMainWindow()
            },
            onOpenPreferences: { [weak self] in
                self?.openPreferences()
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        let win = FloatingDropWindow(contentViewController: hosting)
        win.canAcceptDrops = { [weak viewModel] in
            !(viewModel?.isBusy ?? false)
        }
        win.onTargetChange = { [weak viewModel] targeted in
            viewModel?.isDropTargeted = targeted
        }
        win.onDropURLs = { [weak viewModel] urls in
            viewModel?.handleIncomingURLs(urls)
        }

        viewModel.onFloatingPinChanged = { [weak win] pinned in
            win?.level = pinned ? .floating : .normal
        }

        self.dropWindow = win
    }

    private func setupMainWindow() {
        let rootView = MainWindowView(
            viewModel: viewModel,
            preferences: viewModel.preferences,
            onChooseFiles: { [weak self] in
                self?.chooseFilesFromOpenPanel()
            },
            onOpenPreferences: { [weak self] in
                self?.openPreferences()
            },
            onShowDropWindow: { [weak self] in
                self?.showDropWindow()
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 460),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Peel"
        win.backgroundColor = PeelTheme.paperNS
        win.contentViewController = hosting
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 680, height: 420)
        win.setContentSize(NSSize(width: 760, height: 460))
        win.center()
        win.setFrameAutosaveName("PeelMainWindow")
        self.mainWindow = win
    }

    @objc func showMainWindow() {
        if mainWindow == nil {
            setupMainWindow()
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showDropWindow() {
        if dropWindow == nil {
            setupFloatingDropWindow()
        }
        dropWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func closeCurrentWindow() {
        if let keyWin = NSApp.keyWindow {
            keyWin.performClose(nil)
        } else {
            mainWindow?.orderOut(nil)
        }
    }

    @objc func openPreferences() {
        preferencesController.showWindow()
    }

    @objc func chooseFilesFromOpenPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Select Files to Compress or Archives to Extract"
        panel.prompt = "Continue"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            viewModel.handleIncomingURLs(panel.urls)
        }
    }

    // MARK: - Native Menu Bar

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        appMenu.addItem(
            withTitle: "About Peel",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        let prefsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openPreferences),
            keyEquivalent: ","
        )
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Hide Peel",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = NSMenuItem(
            title: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(
            withTitle: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Peel",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        // File Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenuItem.submenu = fileMenu

        let openItem = NSMenuItem(
            title: "Compress or Extract…",
            action: #selector(chooseFilesFromOpenPanel),
            keyEquivalent: "o"
        )
        openItem.target = self
        fileMenu.addItem(openItem)

        fileMenu.addItem(.separator())
        let closeItem = NSMenuItem(
            title: "Close Window",
            action: #selector(closeCurrentWindow),
            keyEquivalent: "w"
        )
        closeItem.target = self
        fileMenu.addItem(closeItem)

        // Edit Menu (enables ⌘C, ⌘V, ⌘X, ⌘A in Password & Split fields)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        // Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenuItem.submenu = windowMenu

        let mainWinItem = NSMenuItem(
            title: "Peel",
            action: #selector(showMainWindow),
            keyEquivalent: "1"
        )
        mainWinItem.target = self
        windowMenu.addItem(mainWinItem)

        let dropWinItem = NSMenuItem(
            title: "Drop Window",
            action: #selector(showDropWindow),
            keyEquivalent: "2"
        )
        dropWinItem.target = self
        windowMenu.addItem(dropWinItem)
        windowMenu.addItem(
            withTitle: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}

// Entry point
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
