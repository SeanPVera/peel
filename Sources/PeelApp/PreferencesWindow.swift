import AppKit
import PeelKit
import SwiftUI

@MainActor
final class PreferencesWindowController {
    private var window: NSWindow?
    private let viewModel: AppViewModel

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    func showWindow() {
        if let window {
            window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let prefsView = PreferencesView(
            preferences: viewModel.preferences,
            viewModel: viewModel
        )
        let hosting = NSHostingController(rootView: prefsView)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Peel Settings"
        win.backgroundColor = PeelTheme.paperNS
        win.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        win.isReleasedWhenClosed = false
        win.contentViewController = hosting
        win.center()
        self.window = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct PreferencesView: View {
    @ObservedObject var preferences: PeelPreferences
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        Form {
            Section {
                Picker("Default format", selection: $preferences.defaultFormat) {
                    ForEach(viewModel.catalog.createFormats) { fmt in
                        Text(fmt.displayLabel).tag(fmt.name)
                    }
                }
                .onChange(of: preferences.defaultFormat) { _ in
                    viewModel.syncDefaultFormatFromPreferences()
                }

                Picker("When files are dropped", selection: $preferences.defaultDropAction) {
                    ForEach(DropActionPreference.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
                Text("Automatic compresses ordinary files and extracts archives.")
                    .font(.caption)
                    .foregroundStyle(PeelTheme.inkSecondary)
            }

            Section {
                Toggle("Move source files to Trash after compressing", isOn: $preferences.deleteSourceAfterCompress)
                Text("Uses the Finder Trash. Sources are not deleted permanently.")
                    .font(.caption)
                    .foregroundStyle(PeelTheme.inkSecondary)

                Toggle("Ask where to extract", isOn: $preferences.chooseDestinationOnExtract)
            }

            Section {
                Button {
                    registerAsDefaultArchiver()
                } label: {
                    if viewModel.isRegisteringDefault {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Make Peel the default app for archives")
                    }
                }
                .disabled(viewModel.isRegisteringDefault)

                Text("Claims archive types such as 7Z, ZIP, RAR, and TAR. Disk images and installers stay with macOS.")
                    .font(.caption)
                    .foregroundStyle(PeelTheme.inkSecondary)

                if let defaultAppStatus = viewModel.defaultAppStatus {
                    Text(defaultAppStatus)
                        .font(.caption)
                        .foregroundStyle(PeelTheme.inkSecondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 400)
    }

    private func registerAsDefaultArchiver() {
        viewModel.isRegisteringDefault = true
        viewModel.defaultAppStatus = nil
        Task {
            let result = await PeelPreferences.registerAsDefaultArchiveHandler()
            await MainActor.run {
                viewModel.isRegisteringDefault = false
                if result.registeredCount > 0 {
                    viewModel.defaultAppStatus = "✓ Registered Peel as handler for \(result.registeredCount) archive content types."
                } else if let firstErr = result.errors.first {
                    viewModel.defaultAppStatus = "Could not set default handler: \(firstErr)"
                }
            }
        }
    }
}
