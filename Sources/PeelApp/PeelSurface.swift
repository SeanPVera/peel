import AppKit
import PeelKit
import SwiftUI
import UniformTypeIdentifiers

struct SealBand: View {
    @ObservedObject var viewModel: AppViewModel
    var targeted: Bool

    var body: some View {
        HStack(spacing: 0) {
            sealPart(viewModel.isBusy ? viewModel.statusHeadline : viewModel.currentFormatInfo.badgeText)
            divider
            sealPart(viewModel.isBusy ? (viewModel.activeByteSizeText ?? "Working") : viewModel.sealPasswordText)
            divider
            sealPart(viewModel.isBusy ? "Keep Peel open" : viewModel.sealSplitText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(PeelTheme.tape)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(targeted ? PeelTheme.tapeInk.opacity(0.35) : Color.clear)
                .frame(height: targeted ? 2 : 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if viewModel.isBusy {
            return viewModel.statusHeadline
        }
        return "\(viewModel.currentFormatInfo.badgeText), \(viewModel.sealPasswordText), \(viewModel.sealSplitText)"
    }

    private var divider: some View {
        Rectangle()
            .fill(PeelTheme.tapeInk.opacity(0.28))
            .frame(width: 1, height: 14)
    }

    private func sealPart(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(PeelTheme.tapeInk)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
    }
}

struct DropWell: View {
    @ObservedObject var viewModel: AppViewModel
    var targeted: Bool
    var compact: Bool
    var onChooseFiles: () -> Void

    var body: some View {
        VStack(spacing: compact ? 10 : 14) {
            if viewModel.isBusy {
                ProgressView()
                    .controlSize(.regular)
                Text(viewModel.statusHeadline)
                    .font(.system(size: compact ? 13 : 15, weight: .semibold))
                    .foregroundStyle(PeelTheme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if let size = viewModel.activeByteSizeText {
                    Text(size)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(PeelTheme.inkSecondary)
                }
            } else {
                Text(targeted ? "Release to compress or extract" : "Drop files to compress, or an archive to extract")
                    .font(.system(size: compact ? 14 : 16, weight: .semibold))
                    .foregroundStyle(PeelTheme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Choose Files", action: onChooseFiles)
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isBusy)
            }
        }
        .padding(compact ? 18 : 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(targeted ? PeelTheme.tape.opacity(0.18) : PeelTheme.paperRaised)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    targeted ? PeelTheme.tapeInk.opacity(0.55) : PeelTheme.rule,
                    style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: targeted ? [] : [5, 4])
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct ResultLine: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        HStack(spacing: 8) {
            if let url = viewModel.lastCompletedURL {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(PeelTheme.done)
                Text(url.lastPathComponent)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PeelTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Button("Show in Finder") {
                    viewModel.revealInFinder(url)
                }
                .buttonStyle(.link)
            } else if viewModel.preferences.deleteSourceAfterCompress {
                Text("Sources move to Trash after a verified archive is created")
                    .font(.system(size: 11))
                    .foregroundStyle(PeelTheme.warning)
                Spacer()
            } else {
                Text("The last archive or extracted folder appears here")
                    .font(.system(size: 11))
                    .foregroundStyle(PeelTheme.inkSecondary)
                Spacer()
            }
        }
        .frame(minHeight: 22)
    }
}

struct ArchiveOptionsForm: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var revealPassword = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            optionBlock(title: "Format") {
                Picker("Format", selection: $viewModel.selectedFormat) {
                    ForEach(viewModel.catalog.createFormats) { format in
                        Text(format.displayLabel).tag(format.name)
                    }
                }
                .labelsHidden()
                .disabled(viewModel.isBusy)
                .onChange(of: viewModel.selectedFormat) { _ in
                    viewModel.revalidateSplitInput()
                }
            }

            optionBlock(title: "Password", note: viewModel.passwordNote) {
                HStack(spacing: 6) {
                    Group {
                        if revealPassword {
                            TextField("Optional", text: $viewModel.password)
                        } else {
                            SecureField("Optional", text: $viewModel.password)
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .disabled(viewModel.isBusy || !viewModel.currentFormatInfo.supportsPasswordOnCreate)

                    Button {
                        revealPassword.toggle()
                    } label: {
                        Image(systemName: revealPassword ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!viewModel.currentFormatInfo.supportsPasswordOnCreate)
                    .help(revealPassword ? "Hide password" : "Show password")
                    .accessibilityLabel(revealPassword ? "Hide password" : "Show password")
                }
            }

            optionBlock(title: "Split", note: viewModel.inlineValidationWarning) {
                HStack(spacing: 6) {
                    TextField("Single volume", text: $viewModel.splitValue)
                        .textFieldStyle(.roundedBorder)
                        .disabled(viewModel.isBusy)
                        .onChange(of: viewModel.splitValue) { _ in
                            viewModel.revalidateSplitInput()
                        }
                    Picker("Unit", selection: $viewModel.splitUnit) {
                        ForEach(SplitUnit.allCases) { unit in
                            Text(unit.rawValue).tag(unit)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 72)
                    .disabled(viewModel.isBusy)
                    .onChange(of: viewModel.splitUnit) { _ in
                        viewModel.revalidateSplitInput()
                    }
                }
            }
            .foregroundStyle(viewModel.inlineValidationWarning == nil ? PeelTheme.inkSecondary : PeelTheme.warning)

            Spacer(minLength: 0)
        }
    }

    private func optionBlock<Content: View>(
        title: String,
        note: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(PeelTheme.ink)
            content()
            if let note, !note.isEmpty {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(note == viewModel.inlineValidationWarning ? PeelTheme.warning : PeelTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var preferences: PeelPreferences
    var onChooseFiles: () -> Void
    var onOpenPreferences: () -> Void
    var onShowDropWindow: () -> Void

    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    DropWell(
                        viewModel: viewModel,
                        targeted: targeted || viewModel.isDropTargeted,
                        compact: false,
                        onChooseFiles: onChooseFiles
                    )
                    SealBand(viewModel: viewModel, targeted: targeted || viewModel.isDropTargeted)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    ResultLine(viewModel: viewModel)
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Rectangle()
                    .fill(PeelTheme.rule)
                    .frame(width: 1)

                ArchiveOptionsForm(viewModel: viewModel)
                    .padding(18)
                    .frame(width: 248)
            }

            HStack {
                if preferences.deleteSourceAfterCompress {
                    Text("Sources move to Trash after compressing")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PeelTheme.warning)
                }
                Spacer()
                Button("Drop Window", action: onShowDropWindow)
                Button("Settings", action: onOpenPreferences)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
        .background(PeelTheme.paper)
        .frame(minWidth: 680, minHeight: 420)
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            handleDrop(providers)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !viewModel.isBusy else { return false }
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await loadFileURL(provider) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                viewModel.handleIncomingURLs(urls)
            }
        }
        return true
    }
}

struct FloatingDropView: View {
    @ObservedObject var viewModel: AppViewModel
    var onChooseFiles: () -> Void
    var onOpenMainWindow: () -> Void
    var onOpenPreferences: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DropWell(
                viewModel: viewModel,
                targeted: viewModel.isDropTargeted,
                compact: true,
                onChooseFiles: onChooseFiles
            )
            .frame(height: 148)

            SealBand(viewModel: viewModel, targeted: viewModel.isDropTargeted)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            HStack(spacing: 8) {
                Picker("Format", selection: $viewModel.selectedFormat) {
                    ForEach(viewModel.catalog.createFormats) { format in
                        Text(format.displayLabel).tag(format.name)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 120)
                .disabled(viewModel.isBusy)
                .onChange(of: viewModel.selectedFormat) { _ in
                    viewModel.revalidateSplitInput()
                }

                Spacer()

                Button(viewModel.isFloatingPinned ? "Pinned" : "Pin") {
                    viewModel.isFloatingPinned.toggle()
                }
                .help(viewModel.isFloatingPinned ? "Stop keeping the drop window above others" : "Keep the drop window above others")

                Button("Options", action: onOpenMainWindow)
                Button("Settings", action: onOpenPreferences)
            }

            ResultLine(viewModel: viewModel)
        }
        .padding(14)
        .frame(width: 360, height: 280)
        .background(PeelTheme.paper)
    }
}

func loadFileURL(_ provider: NSItemProvider) async -> URL? {
    await withCheckedContinuation { continuation in
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            if let url = item as? URL {
                continuation.resume(returning: url)
            } else if let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) {
                continuation.resume(returning: url)
            } else if let string = item as? String {
                continuation.resume(returning: URL(string: string))
            } else {
                continuation.resume(returning: nil)
            }
        }
    }
}
