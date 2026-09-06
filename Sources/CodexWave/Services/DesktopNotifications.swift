import Foundation
import UserNotifications

@MainActor
final class DesktopNotifications: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    var status = "Not requested"

    override init() {
        super.init()
        center.delegate = self
    }

    func authorize() async -> String {
        do {
            let granted = try await center.requestAuthorization(options: [.alert])
            status = granted ? "Allowed" : "Not allowed. Enable notifications in System Settings."
        } catch { status = "Notification permission unavailable: \(error.localizedDescription)" }
        return status
    }

    func refreshStatus() async -> String {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional: return "Allowed"
        case .denied: return "Not allowed. Enable notifications in System Settings."
        default: return "Permission has not been granted yet."
        }
    }

    func send(title: String, body: String) async -> String {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return "macOS notification unavailable: permission not granted."
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        // Sound is owned by the signal profile, never duplicated by macOS notifications.
        do {
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            return "macOS notification requested."
        } catch { return "macOS notification could not be requested." }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
