import AppKit
import Foundation
import PeelKit
import UserNotifications

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    private static let outputPathKey = "outputPath"
    private var isConfigured = false

    private override init() {
        super.init()
    }

    private var canUseUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func configureIfAvailable() {
        guard canUseUserNotifications, !isConfigured else { return }
        isConfigured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func postSuccessNotification(title: String, outputURL: URL) {
        guard canUseUserNotifications else { return }
        configureIfAvailable()

        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = outputURL.lastPathComponent
        content.body = outputURL.path
        content.sound = .default
        content.userInfo = [Self.outputPathKey: outputURL.path]

        let request = UNNotificationRequest(
            identifier: "peel.done.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    // Show notification banner even when Peel is currently frontmost
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    // Clicking the notification reveals the output file/folder in Finder
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let path = response.notification.request.content.userInfo[Self.outputPathKey] as? String {
            let revealURL = ArchiveNaming.resolveRevealURL(forReportedPath: path)
            DispatchQueue.main.async {
                NSWorkspace.shared.activateFileViewerSelecting([revealURL])
            }
        }
        completionHandler()
    }
}
