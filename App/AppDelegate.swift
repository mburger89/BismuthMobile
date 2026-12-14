import BismuthMobileKit
import UIKit
import UserNotifications

/// Remote-notification registration and the Allow / Deny buttons on approval notifications.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([Self.approvalCategory])
        if !LaunchOptions().previewMac { application.registerForRemoteNotifications() }
        return true
    }

    static var approvalCategory: UNNotificationCategory {
        let allow = UNNotificationAction(identifier: NotificationActions.allow, title: "Allow", options: [.authenticationRequired])
        let deny = UNNotificationAction(identifier: NotificationActions.deny, title: "Deny", options: [.authenticationRequired])
        return UNNotificationCategory(identifier: NotificationActions.category, actions: [allow, deny],
                                      intentIdentifiers: [], options: [])
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in
            AppState.shared.pushRegistrationError = nil
            await AppState.shared.receivedPushToken(token)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        let text = error.localizedDescription
        Task { @MainActor in AppState.shared.pushRegistrationError = text }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let info = response.notification.request.content.userInfo
        let chat = info[NotificationActions.chatIDKey] as? String
        let block = info[NotificationActions.blockIDKey] as? String
        await Self.handle(action: action, chat: chat, block: block)
    }

    @MainActor
    private static func handle(action: String, chat: String?, block: String?) async {
        if action == NotificationActions.allow || action == NotificationActions.deny {
            var userInfo: [AnyHashable: Any] = [:]
            if let chat { userInfo[NotificationActions.chatIDKey] = chat }
            if let block { userInfo[NotificationActions.blockIDKey] = block }
            let result = await NotificationActions.handle(actionID: action, userInfo: userInfo, credentials: AppState.shared.credentials)
            if result == .unreachable { await postUnreachable() }
        } else if action == UNNotificationDefaultActionIdentifier, let chat, let id = UUID(uuidString: chat) {
            AppState.shared.openChat(id)
        }
    }

    @MainActor
    private static func postUnreachable() async {
        let content = UNMutableNotificationContent()
        content.title = "Couldn't reach your Mac"
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
