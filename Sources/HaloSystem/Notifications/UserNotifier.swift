import Foundation
import HaloKit

/// Native notifications with action buttons, behind the Notifier port.
///
/// A notice's choices become its buttons: open is Show, allow is Allow, deny is Deny.
/// A click on the notification returns open. A dismissal returns nothing.
public actor UserNotifier: Notifier {
    private let center: any NoticeCenter
    private let pressed = Broadcast<NoticeAction>()
    private var setup: Task<Void, Never>?
    /// The first ask for the permission to post: the Allow button of the onboarding, else the first notice.
    private var firstAsk: Task<Bool, Never>?
    /// Notifications › Sound for Needs you.
    private var sound = true

    public init(center: any NoticeCenter) {
        self.center = center
        center.listen { [pressed] response in
            guard let action = Self.action(for: response) else { return }
            pressed.yield(action)
        }
    }

    /// The notifier on the system notification center. Call it only from an app bundle.
    public static func system() -> UserNotifier {
        UserNotifier(center: SystemNoticeCenter())
    }

    /// Asks the person for permission to post, as the Allow button of the onboarding does.
    /// Halo never asks at launch. A notice that comes first asks by itself.
    public func authorize() async -> Bool {
        let ask = Task { [center] in await center.authorize() }
        firstAsk = firstAsk ?? ask
        return await ask.value
    }

    /// What macOS holds for Halo now. It shows no prompt.
    public func status() async -> NoticeStatus {
        await center.status()
    }

    public func post(_ notice: Notice) async {
        await askOnce()
        await registerCategories()
        await center.add(Self.request(for: notice, sound: sound))
    }

    /// The setting "Sound for Needs you". The app sets it at launch and on each change.
    public func playsSound(_ on: Bool) {
        sound = on
    }

    public func retract(_ id: NoticeID) async {
        await center.remove([id.raw])
    }

    public nonisolated func actions() -> AsyncStream<NoticeAction> {
        pressed.subscribe()
    }

    /// The first notice asks macOS, and every notice waits for the answer. macOS shows its prompt only when
    /// it holds no answer yet.
    private func askOnce() async {
        if firstAsk == nil {
            firstAsk = Task { [center] in await center.authorize() }
        }
        _ = await firstAsk?.value
    }

    /// Every post waits for the one registration of the categories.
    private func registerCategories() async {
        if setup == nil {
            setup = Task { [center] in await center.register(Self.categories) }
        }
        await setup?.value
    }

    // MARK: - Mapping

    /// One category for each ordered set of choices, so any `Notice.choices` has its buttons.
    static let categories: [NoticeCategory] = {
        let all = NoticeChoice.allCases
        let pairs = all.flatMap { first in all.filter { $0 != first }.map { [first, $0] } }
        let triples = pairs.flatMap { pair in all.filter { !pair.contains($0) }.map { pair + [$0] } }
        let sets = all.map { [$0] } + pairs + triples
        return sets.map { NoticeCategory(identifier: category(for: $0), buttons: $0.map(button)) }
    }()

    static func category(for choices: [NoticeChoice]) -> String {
        "halo." + choices.map(\.rawValue).joined(separator: ".")
    }

    static func button(for choice: NoticeChoice) -> NoticeButton {
        switch choice {
        case .open: NoticeButton(identifier: choice.rawValue, title: "Show", style: .opensApp)
        case .allow: NoticeButton(identifier: choice.rawValue, title: "Allow")
        case .deny: NoticeButton(identifier: choice.rawValue, title: "Deny", style: .destructive)
        }
    }

    static func request(for notice: Notice, sound: Bool = true) -> NoticeRequest {
        var request = NoticeRequest(identifier: notice.id.raw, title: notice.title, body: notice.body)
        request.category = notice.choices.isEmpty ? nil : category(for: notice.choices)
        request.thread = notice.node?.raw
        request.sound = sound && notice.kind == .needsYou
        return request
    }

    static func action(for response: NoticeResponse) -> NoticeAction? {
        let choice = response.action == NoticeResponse.click ? .open : NoticeChoice(rawValue: response.action)
        return choice.map { NoticeAction(notice: NoticeID(raw: response.request), choice: $0) }
    }
}
