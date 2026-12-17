import AppKit
import PeelKit
import SwiftUI

// MARK: - Borderless Always-Able-To-Front Floating Window (Native NSDraggingDestination)

final class FloatingDropWindow: NSWindow {
    var canAcceptDrops: (() -> Bool)?
    var onTargetChange: ((Bool) -> Void)?
    var onDropURLs: (([URL]) -> Void)?

    init(contentViewController: NSViewController) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 328, height: 416),
            styleMask: [.borderless, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.title = "Peel"
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.level = .floating
        self.isMovableByWindowBackground = true
        self.isReleasedWhenClosed = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.contentViewController = contentViewController
        self.center()
        self.setFrameAutosaveName("PeelFloatingDropWindow")
        self.registerForDraggedTypes([.fileURL])
    }

    // Required on borderless NSWindow so SecureField & TextField receive keyboard focus
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performMiniaturize(_ sender: Any?) {
        miniaturize(sender)
    }

    override func performClose(_ sender: Any?) {
        orderOut(sender)
    }

    private func extractFileURLs(from sender: NSDraggingInfo) -> [URL] {
        let pb = sender.draggingPasteboard
        let urls = pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]
        return urls ?? []
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard (canAcceptDrops?() ?? true), !extractFileURLs(from: sender).isEmpty else {
            return []
        }
        onTargetChange?(true)
        return .copy
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard (canAcceptDrops?() ?? true), !extractFileURLs(from: sender).isEmpty else {
            return []
        }
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        onTargetChange?(false)
    }

    func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        (canAcceptDrops?() ?? true) && !extractFileURLs(from: sender).isEmpty
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargetChange?(false)
        let urls = extractFileURLs(from: sender)
        guard (canAcceptDrops?() ?? true), !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }

    func concludeDragOperation(_ sender: NSDraggingInfo?) {
        onTargetChange?(false)
    }
}

// MARK: - Original Vector Format Icon Badge

struct FormatBadgeIconView: View {
    let format: PeelFormatInfo
    let isTargeted: Bool

    private var palette: (top: Color, bottom: Color) {
        switch format.name {
        case "7z":
            return (Color(red: 0.99, green: 0.62, blue: 0.16), Color(red: 0.91, green: 0.36, blue: 0.09))
        case "zip":
            return (Color(red: 0.24, green: 0.56, blue: 0.98), Color(red: 0.14, green: 0.38, blue: 0.86))
        case "tar", "tar.gz", "tar.bz2", "tar.xz", "tar.zst", "tar.lz4":
            return (Color(red: 0.18, green: 0.72, blue: 0.53), Color(red: 0.09, green: 0.52, blue: 0.37))
        case "dmg", "iso", "wim":
            return (Color(red: 0.45, green: 0.52, blue: 0.64), Color(red: 0.28, green: 0.34, blue: 0.45))
        default:
            return (Color(red: 0.62, green: 0.43, blue: 0.95), Color(red: 0.44, green: 0.25, blue: 0.80))
        }
    }

    var body: some View {
        ZStack {
            // Document parcel body
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [palette.top, palette.bottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 72, height: 84)
                .shadow(color: palette.bottom.opacity(0.32), radius: isTargeted ? 12 : 6, y: 4)

            // Zipper track motif
            VStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.white.opacity(0.65))
                        .frame(width: 9, height: 3)
                        .offset(x: idx.isMultiple(of: 2) ? -2.5 : 2.5)
                }
            }
            .offset(y: -14)

            // Peeled corner accent
            VStack {
                HStack {
                    Spacer()
                    Image(systemName: "arrow.down.left.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(6)
                }
                Spacer()
            }
            .frame(width: 72, height: 84)

            // Format label pill
            VStack {
                Spacer()
                Text(format.badgeText)
                    .font(.system(size: format.badgeText.count > 5 ? 10.5 : 12.5, weight: .heavy, design: .rounded))
                    .tracking(0.4)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.24), in: Capsule())
                    .padding(.bottom, 9)
            }
            .frame(width: 72, height: 84)
        }
        .scaleEffect(isTargeted ? 1.06 : 1.0)
        .animation(.spring(response: 0.24, dampingFraction: 0.72), value: isTargeted)
    }
}

// MARK: - Translucent Window Background

struct FrostedWindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 18
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Main Floating Drop Window View

struct DropWindowContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var preferences: PeelPreferences
    let onCloseWindow: () -> Void
    let onMinimizeWindow: () -> Void
    let onOpenPreferences: () -> Void
    let onChooseFiles: () -> Void

    var body: some View {
        ZStack {
            FrostedWindowMaterial()

            VStack(spacing: 12) {
                headerBar
                dropTargetZone
                controlsCard
                footerBar
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 12)
        }
        .frame(width: 328, height: 416)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    viewModel.isDropTargeted ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.12),
                    lineWidth: viewModel.isDropTargeted ? 2 : 1
                )
        )
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button(action: onCloseWindow) {
                Circle()
                    .fill(Color(red: 1.0, green: 0.37, blue: 0.34))
                    .frame(width: 12, height: 12)
                    .overlay(
                        Image(systemName: "xmark")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.black.opacity(0.55))
                    )
            }
            .buttonStyle(.plain)
            .help("Close Drop Window (⌘W) — Dock drops stay active")

            Button(action: onMinimizeWindow) {
                Circle()
                    .fill(Color(red: 1.0, green: 0.74, blue: 0.18))
                    .frame(width: 12, height: 12)
                    .overlay(
                        Image(systemName: "minus")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.black.opacity(0.55))
                    )
            }
            .buttonStyle(.plain)
            .help("Minimize Window")

            Spacer()

            Text("peel")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.85))

            Spacer()

            Button {
                viewModel.isFloatingPinned.toggle()
            } label: {
                Image(systemName: viewModel.isFloatingPinned ? "pin.fill" : "pin.slash")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(viewModel.isFloatingPinned ? Color.accentColor : .secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(viewModel.isFloatingPinned ? "Floating Above Other Windows" : "Pin Window Above Others")

            Button(action: onOpenPreferences) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")
        }
    }

    private var dropTargetZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(viewModel.isDropTargeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))

            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    viewModel.isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.28),
                    style: StrokeStyle(lineWidth: viewModel.isDropTargeted ? 2 : 1.25, dash: [6, 4])
                )

            if viewModel.isBusy {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text(viewModel.statusHeadline)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let sizeText = viewModel.activeByteSizeText {
                        Text(sizeText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
            } else {
                VStack(spacing: 8) {
                    FormatBadgeIconView(
                        format: viewModel.currentFormatInfo,
                        isTargeted: viewModel.isDropTargeted
                    )

                    Text(viewModel.isDropTargeted ? "Release to Run peel" : "Drop Files or Archives Here")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    HStack(spacing: 4) {
                        Text("Files → \(viewModel.currentFormatInfo.badgeText) · Archives → Extract ·")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Button("Browse…", action: onChooseFiles)
                            .buttonStyle(.link)
                            .font(.system(size: 10.5, weight: .medium))
                    }
                }
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 158)
    }

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Format")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .leading)

                Picker("", selection: $viewModel.selectedFormat) {
                    ForEach(viewModel.catalog.createFormats) { fmt in
                        Text(fmt.displayLabel).tag(fmt.name)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .disabled(viewModel.isBusy)
                .onChange(of: viewModel.selectedFormat) { _ in
                    viewModel.revalidateSplitInput()
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Password")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 58, alignment: .leading)

                    SecureField(
                        viewModel.currentFormatInfo.supportsPasswordOnCreate ? "Optional" : "7z / ZIP only",
                        text: $viewModel.password
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .disabled(viewModel.isBusy || !viewModel.currentFormatInfo.supportsPasswordOnCreate)
                }

                Text(viewModel.currentFormatInfo.passwordSchemeHint)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 64)
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Split")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 58, alignment: .leading)

                    TextField("Single volume", text: $viewModel.splitValue)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .disabled(viewModel.isBusy)
                        .onChange(of: viewModel.splitValue) { _ in
                            viewModel.revalidateSplitInput()
                        }

                    Picker("", selection: $viewModel.splitUnit) {
                        ForEach(SplitUnit.allCases) { unit in
                            Text(unit.rawValue).tag(unit)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 68)
                    .disabled(viewModel.isBusy)
                    .onChange(of: viewModel.splitUnit) { _ in
                        viewModel.revalidateSplitInput()
                    }
                }

                if let warning = viewModel.inlineValidationWarning {
                    Text(warning)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.orange)
                        .padding(.leading, 64)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    private var footerBar: some View {
        HStack {
            if let doneURL = viewModel.lastCompletedURL {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.green)
                Text(doneURL.lastPathComponent)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Show in Finder") {
                    viewModel.revealInFinder(doneURL)
                }
                .buttonStyle(.link)
                .font(.system(size: 10.5, weight: .semibold))
            } else {
                Text(viewModel.engineVersion.isEmpty ? "Dock drop ready" : "\(viewModel.engineVersion) · Dock drop ready")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer()
                if preferences.deleteSourceAfterCompress {
                    Label("Trash source", systemImage: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                }
            }
        }
        .frame(height: 16)
    }
}
