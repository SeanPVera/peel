import SwiftUI
import PeelCore
import UniformTypeIdentifiers

struct DropView: View {
    @ObservedObject var session: Session
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var accent: Color {
        scheme == .dark ? Color(red: 1, green: 0.64, blue: 0.28) : Color(red: 0.78, green: 0.31, blue: 0.05)
    }

    private var summary: String {
        switch session.action {
        case .automatic: return "Compress files or extract archives"
        case .ask: return "Choose an action for each drop"
        case .compress: return "Compress everything you drop"
        case .extract: return "Extract archives into new folders"
        }
    }

    private var encryption: String {
        switch session.format.name {
        case "7z": return "AES-256 · File names encrypted"
        case "zip": return "Legacy Zip 2.0 · ZipCrypto"
        default: return "Encryption requires 7z or ZIP"
        }
    }

    private var dropZone: some View {
        Button { session.choose() } label: {
            VStack(spacing: 4) {
                if let status = session.busy {
                    ProgressView().controlSize(.regular).padding(.bottom, 8)
                    Text(status).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                    Text(session.queueCount == 0 ? "You can drop more items" : "\(session.queueCount) waiting")
                        .foregroundStyle(.secondary).font(.callout)
                } else {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().interpolation(.high).frame(width: 80, height: 80)
                        .overlay(alignment: .bottomTrailing) {
                            Text(session.format.name.uppercased())
                                .font(.system(size: 11, weight: .heavy, design: .rounded))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .foregroundColor(.white).background(Color(red: 0.18, green: 0.17, blue: 0.15), in: Capsule())
                                .offset(x: 9, y: -4)
                        }
                        .scaleEffect(session.targeted ? 1.09 : 1)
                    Text(session.targeted ? "Release to begin" : "Drop files here")
                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                    Text("Choose Files…").foregroundColor(accent).font(.callout.weight(.semibold)).padding(.top, 5)
                }
            }
            .padding(.horizontal, 18).frame(maxWidth: .infinity).frame(height: 188)
            .background(accent.opacity(session.targeted ? 0.16 : 0.055), in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(accent.opacity(session.targeted ? 1 : 0.5),
                style: StrokeStyle(lineWidth: session.targeted ? 2 : 1.3, lineCap: .round, dash: [5, 5])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose files or folders")
        .animation(.easeOut(duration: 0.12), value: session.targeted)
    }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Text("peel").font(.system(size: 19, weight: .heavy, design: .rounded))
                HStack {
                    Button(action: close) { Image(systemName: "xmark.circle.fill").font(.system(size: 16)) }
                        .help("Close Window (⌘W)").accessibilityLabel("Close Window")
                    Spacer()
                    Button(action: session.openPreferences) { Image(systemName: "gearshape").font(.system(size: 15)) }
                        .help("Settings (⌘,)").accessibilityLabel("Settings")
                }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            dropZone
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("Format")
                    Picker("Format", selection: Binding(get: { session.format.name }, set: { name in
                        if let format = session.creation.first(where: { $0.name == name }) { session.select(format) }
                    })) {
                        ForEach(session.creation, id: \.name) { item in
                            Text(item.name.uppercased()).tag(item.name)
                        }
                    }.labelsHidden()
                }
                GridRow(alignment: .top) {
                    Text("Password").padding(.top, 4)
                    VStack(alignment: .leading, spacing: 5) {
                        SecureField("Optional", text: $session.password)
                            .accessibilityLabel("Compression password")
                            .disabled(!session.format.supportsPassword)
                        Text(encryption).font(.caption).foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("Split size")
                    HStack(spacing: 6) {
                        TextField("No split", text: $session.split)
                            .accessibilityLabel("Volume size")
                        Picker("Unit", selection: $session.unit) {
                            ForEach(SplitUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().frame(width: 76)
                    }
                    .disabled(!session.format.supportsSplit)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(.horizontal, 4)
            .disabled(session.action == .extract)
            Divider()
            if let url = session.lastOutput {
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Image(systemName: "magnifyingglass")
                    }
                }
                .help("Reveal \(url.path) in Finder").buttonStyle(.plain)
            } else {
                Label(session.trash ? "Originals go to Trash after compression" : "Saved next to the originals",
                      systemImage: session.trash ? "trash" : "folder")
                    .foregroundStyle(.secondary).font(.callout)
            }
        }
        .padding(18).frame(width: 344)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.primary.opacity(0.12)))
        .onDrop(of: [UTType.fileURL], isTargeted: $session.targeted) { providers in
            let items = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
            guard !items.isEmpty else { return false }
            Task { @MainActor in
                var urls = [URL]()
                for item in items {
                    let data: Data? = await withCheckedContinuation { continuation in
                        item.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                            continuation.resume(returning: data)
                        }
                    }
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                        showError(PeelError("Couldn’t read the entire selection. Try Choose Files instead."))
                        return
                    }
                    urls.append(url)
                }
                session.enqueue(urls)
            }
            return true
        }
    }
}

private final class Registration: ObservableObject {
    @Published var selectedExtension = "7z"
    @Published var result = ""
    @Published var changingDefault = false
}

struct Preferences: View {
    @ObservedObject var session: Session
    @StateObject private var registration = Registration()

    var body: some View {
        Form {
            Section("Compression") {
                Picker("Default format", selection: $session.defaultFormat) {
                    ForEach(session.creation, id: \.name) { Text($0.name.uppercased()).tag($0.name) }
                }
                Toggle("Move originals to Trash after compression", isOn: $session.trash)
            }
            Section {
                Picker("Drop action", selection: $session.action) {
                    ForEach(DropAction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Text("Automatic extracts archive-only selections and compresses everything else.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Window and Dock") }
            Section("Open in Finder") {
                Picker("Archive extension", selection: $registration.selectedExtension) {
                    ForEach((session.formats.flatMap(\.suffixes) + ["001"]).sorted(), id: \.self) {
                        Text(".\($0)").tag($0)
                    }
                }.onChange(of: registration.selectedExtension) { _ in registration.result = "" }
                HStack {
                    Text(registration.result).foregroundStyle(.secondary).font(.callout)
                    Spacer()
                    Button("Set as Default App…") { setDefault() }
                }
                Text("macOS applies the change to the file type, including any other extensions that share it.")
                    .font(.callout).foregroundStyle(.secondary)
            }.disabled(registration.changingDefault)
        }
        .formStyle(.grouped)
        .frame(width: 444, height: 470)
    }

    private func setDefault() {
        guard let type = UTType(filenameExtension: registration.selectedExtension), !type.isDynamic else {
            showError(PeelError("macOS hasn’t registered this archive type yet. Move peel to Applications and reopen it."))
            return
        }
        registration.changingDefault = true
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
            DispatchQueue.main.async {
                registration.changingDefault = false
                if let error { showError(error) }
                else { registration.result = "Default app set for .\(registration.selectedExtension)" }
            }
        }
    }
}
