import Foundation
import HaloKit
import HaloSystem
import UserNotifications
import XCTest

/// UserNotifier on a fake center. No test posts a real notification.
final class UserNotifierTests: XCTestCase {
    private let lantern = NodeID(raw: "claude-code/session/lantern")

    private func permissionNotice(choices: [NoticeChoice]) -> Notice {
        Notice(
            id: NoticeID(raw: "notice-perm-1"), kind: .needsYou, title: "LANTERN", body: "Bash: npm test",
            node: lantern, permission: PermissionID(raw: "perm-1"), choices: choices
        )
    }

    func test_R4_permissionNoticeActionReturnsThroughActions() async throws {
        let center = FakeNoticeCenter()
        let notifier = UserNotifier(center: center)
        let pressed = Collected(notifier.actions())

        await notifier.post(permissionNotice(choices: [.allow, .deny]))
        XCTAssertEqual(center.buttons(of: "notice-perm-1").map(\.title), ["Allow", "Deny"])
        center.press("allow", on: "notice-perm-1")

        let action = await pressed.first(within: .seconds(1)) { _ in true }
        XCTAssertEqual(action, NoticeAction(notice: NoticeID(raw: "notice-perm-1"), choice: .allow))
    }

    func test_R4_clickOnTheNoticeReturnsOpen() async throws {
        let center = FakeNoticeCenter()
        let notifier = UserNotifier(center: center)
        let pressed = Collected(notifier.actions())

        await notifier.post(permissionNotice(choices: [.allow, .deny]))
        center.press(NoticeResponse.click, on: "notice-perm-1")

        let action = await pressed.first(within: .seconds(1)) { _ in true }
        XCTAssertEqual(action?.choice, .open)
    }

    func test_R4_dismissalReturnsNoAction() async throws {
        let center = FakeNoticeCenter()
        let notifier = UserNotifier(center: center)
        let pressed = Collected(notifier.actions())

        await notifier.post(permissionNotice(choices: [.allow, .deny]))
        center.press(NoticeResponse.dismiss, on: "notice-perm-1")
        center.press("deny", on: "notice-perm-1")

        let action = await pressed.first(within: .seconds(1)) { _ in true }
        XCTAssertEqual(action?.choice, .deny)
    }

    func test_R4_soundForNeedsYouFollowsItsSetting() async {
        let center = FakeNoticeCenter()
        let notifier = UserNotifier(center: center)
        await notifier.post(permissionNotice(choices: [.allow, .deny]))
        await notifier.playsSound(false)
        await notifier.post(permissionNotice(choices: [.allow, .deny]))
        XCTAssertEqual(center.requests.map(\.sound), [true, false])
    }

    func test_R4_riskyNoticeOffersShowAndDenyOnly() async throws {
        let center = FakeNoticeCenter()
        let notifier = UserNotifier(center: center)

        await notifier.post(permissionNotice(choices: [.open, .deny]))

        let buttons = center.buttons(of: "notice-perm-1")
        XCTAssertEqual(buttons.map(\.title), ["Show", "Deny"])
        XCTAssertEqual(buttons.map(\.style), [.opensApp, .destructive])
    }

    func test_R4_noticeWithoutChoicesHasNoButtons() async throws {
        let center = FakeNoticeCenter()
        let notifier = UserNotifier(center: center)
        let finished = Notice(id: NoticeID(raw: "notice-turn-1"), kind: .turnFinished, title: "MERIDIAN", body: "Turn finished", node: lantern)

        await notifier.post(finished)

        let request = try XCTUnwrap(center.requests.first)
        XCTAssertNil(request.category)
        XCTAssertEqual(request.title, "MERIDIAN")
        XCTAssertEqual(request.body, "Turn finished")
        XCTAssertEqual(request.thread, lantern.raw)
    }

    func test_R4_retractRemovesTheNotice() async throws {
        let center = FakeNoticeCenter()
        let notifier = UserNotifier(center: center)

        await notifier.post(permissionNotice(choices: [.allow, .deny]))
        await notifier.retract(NoticeID(raw: "notice-perm-1"))

        XCTAssertEqual(center.removed, ["notice-perm-1"])
    }

    func test_R4_systemCenterNamesClickAndDismissal() {
        XCTAssertEqual(SystemNoticeCenter.action(UNNotificationDefaultActionIdentifier), NoticeResponse.click)
        XCTAssertEqual(SystemNoticeCenter.action(UNNotificationDismissActionIdentifier), NoticeResponse.dismiss)
        XCTAssertEqual(SystemNoticeCenter.action("allow"), "allow")
    }
}

/// Records what UserNotifier asks of the center, and plays the person's answers.
final class FakeNoticeCenter: NoticeCenter, @unchecked Sendable {
    private let lock = NSLock()
    private var categories: [NoticeCategory] = []
    private var added: [NoticeRequest] = []
    private var gone: [String] = []
    private var handler: (@Sendable (NoticeResponse) -> Void)?

    var requests: [NoticeRequest] { lock.withLock { added } }
    var removed: [String] { lock.withLock { gone } }

    /// The buttons a person sees on a posted request.
    func buttons(of identifier: String) -> [NoticeButton] {
        lock.withLock {
            let category = added.last { $0.identifier == identifier }?.category
            return categories.first { $0.identifier == category }?.buttons ?? []
        }
    }

    func press(_ action: String, on request: String) {
        lock.withLock { handler }?(NoticeResponse(request: request, action: action))
    }

    func authorize() async -> Bool { true }
    func register(_ categories: [NoticeCategory]) async { lock.withLock { self.categories = categories } }
    func add(_ request: NoticeRequest) async { lock.withLock { added.append(request) } }
    func remove(_ identifiers: [String]) async { lock.withLock { gone += identifiers } }
    func listen(_ handler: @escaping @Sendable (NoticeResponse) -> Void) { lock.withLock { self.handler = handler } }
}
