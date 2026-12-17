import Foundation

/// The notification center behind UserNotifier. The real one needs an app bundle,
/// so tests give UserNotifier a fake one. A test never posts a real notification.
public protocol NoticeCenter: Sendable {
    /// Asks the person for permission to post. True when granted. macOS shows its prompt only the first time.
    func authorize() async -> Bool
    /// What macOS holds for Halo now. It shows no prompt.
    func status() async -> NoticeStatus
    /// Replaces every category, so each set of buttons has one.
    func register(_ categories: [NoticeCategory]) async
    /// Posts a request. A request with the identifier of a delivered one replaces it.
    func add(_ request: NoticeRequest) async
    /// Removes delivered and pending requests.
    func remove(_ identifiers: [String]) async
    /// Sets the one handler that receives each response: a button, a click, or a dismissal.
    func listen(_ handler: @escaping @Sendable (NoticeResponse) -> Void)
}

/// The answer macOS holds to the notifications prompt.
public enum NoticeStatus: Sendable, Equatable {
    case unasked, allowed, denied
}

/// One notification, in plain values.
public struct NoticeRequest: Sendable, Equatable {
    public var identifier: String
    public var title: String
    public var body: String
    public var category: String?            // NoticeCategory.identifier, nil for no buttons
    public var thread: String?               // notices of one node group together
    public var sound = false

    public init(identifier: String, title: String, body: String) {
        self.identifier = identifier
        self.title = title
        self.body = body
    }
}

/// A set of buttons, registered once and named by requests.
public struct NoticeCategory: Sendable, Hashable {
    public var identifier: String
    public var buttons: [NoticeButton]

    public init(identifier: String, buttons: [NoticeButton]) {
        self.identifier = identifier
        self.buttons = buttons
    }
}

public struct NoticeButton: Sendable, Hashable {
    public enum Style: Sendable, Hashable { case plain, destructive, opensApp }

    public var identifier: String            // NoticeChoice.rawValue
    public var title: String
    public var style: Style

    public init(identifier: String, title: String, style: Style = .plain) {
        self.identifier = identifier
        self.title = title
        self.style = style
    }
}

/// What the person did with a notification. `action` is a button identifier,
/// `NoticeResponse.click` for a click on the notification, or `NoticeResponse.dismiss`.
public struct NoticeResponse: Sendable, Equatable {
    public static let click = "click"
    public static let dismiss = "dismiss"

    public var request: String
    public var action: String

    public init(request: String, action: String) {
        self.request = request
        self.action = action
    }
}
