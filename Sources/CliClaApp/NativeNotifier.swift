import Foundation
import UserNotifications

/// Safely delivers native macOS Notification Center alerts when running as a bundled `.app`.
/// Automatically no-ops when launched unbundled via `swift run` so it never crashes.
public enum NativeNotifier {
    public static func requestPermissionIfBundled() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    public static func sendDiskAlert(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "clicla.alert.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
