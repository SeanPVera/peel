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
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Peel Settings"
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
                Picker("Default Archive Format:", selection: $preferences.defaultFormat) {
                    ForEach(viewModel.catalog.createFormats) { fmt in
                        Text(fmt.displayLabel).tag(fmt.name)
                    }
                }
                .onChange(of: preferences.defaultFormat) { _ in
                    viewModel.syncDefaultFormatFromPreferences()
                }

                Picker("Default Drop Action:", selection: $preferences.defaultDropAction) {
                    ForEach(DropActionPreference.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
            }

            Section {
                Toggle("Move source files to Trash after compressing", isOn: $preferences.deleteSourceAfterCompress)
                Text("Uses macOS Finder Trash (NSWorkspace.recycle). Source files are never deleted permanently.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Ask for destination folder when extracting", isOn: $preferences.chooseDestinationOnExtract)
            }

            Section {
                HStack(spacing: 10) {
                    Button {
                        registerAsDefaultArchiver()
                    } label: {
                        if viewModel.isRegisteringDefault {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Set Peel as Default App for Archives")
                        }
                    }
                    .disabled(viewModel.isRegisteringDefault)

                    Spacer()
                }

                Text("Registers Peel with Launch Services for 7z, ZIP, RAR, TAR, GZIP, BZIP2, XZ, ZSTD, DMG, ISO, WIM, and 40+ archive extensions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let defaultAppStatus = viewModel.defaultAppStatus {
                    Text(defaultAppStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 340)
    }

    private func registerAsDefaultArchiver() {
        viewModel.isRegisteringDefault = true
        viewModel.defaultAppStatus = nil
        let exts = viewModel.catalog.allExtensions
        Task {
            let result = await PeelPreferences.registerAsDefaultArchiveHandler(extensions: exts)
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
