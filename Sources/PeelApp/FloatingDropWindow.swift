import AppKit
import PeelKit
import SwiftUI

final class FloatingDropWindow: NSWindow {
    var canAcceptDrops: (() -> Bool)?
    var onTargetChange: ((Bool) -> Void)?
    var onDropURLs: (([URL]) -> Void)?

    init(contentViewController: NSViewController) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 308),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        self.title = "Peel Drop"
        self.backgroundColor = PeelTheme.paperNS
        self.level = .floating
        self.isReleasedWhenClosed = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.contentViewController = contentViewController
        self.center()
        self.setFrameAutosaveName("PeelFloatingDropWindow")
        self.registerForDraggedTypes([.fileURL])
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performClose(_ sender: Any?) {
        orderOut(sender)
    }

    private func extractFileURLs(from sender: NSDraggingInfo) -> [URL] {
        let urls = sender.draggingPasteboard.readObjects(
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
