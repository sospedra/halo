import Foundation
import UserNotifications

/// The NoticeCenter on UNUserNotificationCenter. It needs an app bundle: create it only inside Halo.app.
public final class SystemNoticeCenter: NSObject, NoticeCenter, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let center = UNUserNotificationCenter.current()
    private let lock = NSLock()
    private var handler: (@Sendable (NoticeResponse) -> Void)?

    override public init() {
        super.init()
        center.delegate = self
    }

    public func authorize() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    public func status() async -> NoticeStatus {
        Self.status(await center.notificationSettings().authorizationStatus)
    }

    public func register(_ categories: [NoticeCategory]) async {
        center.setNotificationCategories(Set(categories.map(Self.category)))
    }

    public func add(_ request: NoticeRequest) async {
        try? await center.add(Self.request(request))
    }

    public func remove(_ identifiers: [String]) async {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    public func listen(_ handler: @escaping @Sendable (NoticeResponse) -> Void) {
        lock.withLock { self.handler = handler }
    }

    // MARK: - UNUserNotificationCenterDelegate

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let answer = NoticeResponse(
            request: response.notification.request.identifier,
            action: Self.action(response.actionIdentifier)
        )
        lock.withLock { handler }?(answer)
        completionHandler()
    }

    /// Halo shows its notices while it is the front app too.
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    // MARK: - Mapping

    /// The system's click and dismiss identifiers become NoticeResponse.click and NoticeResponse.dismiss.
    public static func action(_ identifier: String) -> String {
        switch identifier {
        case UNNotificationDefaultActionIdentifier: NoticeResponse.click
        case UNNotificationDismissActionIdentifier: NoticeResponse.dismiss
        default: identifier
        }
    }

    /// Provisional and ephemeral grants post too, so they count as allowed.
    public static func status(_ status: UNAuthorizationStatus) -> NoticeStatus {
        switch status {
        case .notDetermined: .unasked
        case .denied: .denied
        default: .allowed
        }
    }

    private static func category(_ category: NoticeCategory) -> UNNotificationCategory {
        UNNotificationCategory(
            identifier: category.identifier,
            actions: category.buttons.map(action),
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
    }

    private static func action(_ button: NoticeButton) -> UNNotificationAction {
        let options: UNNotificationActionOptions = switch button.style {
        case .plain: []
        case .destructive: .destructive
        case .opensApp: .foreground
        }
        return UNNotificationAction(identifier: button.identifier, title: button.title, options: options)
    }

    private static func request(_ request: NoticeRequest) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.categoryIdentifier = request.category ?? ""
        content.threadIdentifier = request.thread ?? ""
        content.sound = request.sound ? .default : nil
        return UNNotificationRequest(identifier: request.identifier, content: content, trigger: nil)
    }
}
