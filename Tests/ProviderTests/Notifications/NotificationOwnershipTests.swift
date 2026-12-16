import Foundation
import HaloClaudeCode
import HaloFixtures
import HaloKit
import XCTest

/// C7 and R4 on a temporary home folder: the settings file and Halo's config are both temporary.
final class NotificationOwnershipTests: XCTestCase {
    var harness: ProviderHarness!

    override func setUpWithError() throws {
        harness = try ProviderHarness(ProviderHarness.Setup(offsets: true))
    }

    override func tearDown() async throws {
        await harness.stop()
    }

    var settingsFile: URL { harness.paths.settingsFile }
    var configFile: URL { harness.folder.appending(path: "config.json") }

    func write(_ object: [String: Any], to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: file)
    }

    func read(_ file: URL) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] ?? [:]
    }

    func test_C7_owningSavesThePersonsValuesAndTurnsClaudeCodeNoticesOff() async throws {
        try write(["preferredNotifChannel": "iterm2", "inputNeededNotifEnabled": true, "model": "opus"], to: settingsFile)
        let result = await harness.provider.perform(.ownNotifications(true))
        XCTAssertEqual(result, .done)
        let settings = try read(settingsFile)
        XCTAssertEqual(settings["preferredNotifChannel"] as? String, "notifications_disabled")
        XCTAssertEqual(settings["inputNeededNotifEnabled"] as? Bool, false)
        XCTAssertEqual(settings["agentPushNotifEnabled"] as? Bool, false)
        XCTAssertEqual(settings["model"] as? String, "opus")
        let saved = try XCTUnwrap(read(configFile)["notifications"] as? [String: Any])
        XCTAssertEqual(saved["preferredNotifChannel"] as? String, "iterm2")
        XCTAssertEqual(saved["inputNeededNotifEnabled"] as? Bool, true)
        XCTAssertNil(saved["agentPushNotifEnabled"])
    }

    func test_C7_givingBackRestoresTheSavedValuesAndRemovesAbsentKeys() async throws {
        try write(["preferredNotifChannel": "iterm2", "model": "opus"], to: settingsFile)
        _ = await harness.provider.perform(.ownNotifications(true))
        let result = await harness.provider.perform(.ownNotifications(false))
        XCTAssertEqual(result, .done)
        let settings = try read(settingsFile)
        XCTAssertEqual(settings["preferredNotifChannel"] as? String, "iterm2")
        XCTAssertNil(settings["inputNeededNotifEnabled"])
        XCTAssertNil(settings["agentPushNotifEnabled"])
        XCTAssertEqual(settings["model"] as? String, "opus")
        XCTAssertNil(try read(configFile)["notifications"])
    }

    func test_C7_owningTwiceKeepsTheFirstSavedCopy() async throws {
        try write(["preferredNotifChannel": "terminal_bell"], to: settingsFile)
        _ = await harness.provider.perform(.ownNotifications(true))
        _ = await harness.provider.perform(.ownNotifications(true))
        _ = await harness.provider.perform(.ownNotifications(false))
        XCTAssertEqual(try read(settingsFile)["preferredNotifChannel"] as? String, "terminal_bell")
    }

    func test_C7_theConfigKeepsItsOtherKeysAndMode0600() async throws {
        try write(["port": 47600, "token": "abc", "statusLine": ["command": "echo hi"]], to: configFile)
        try write([:], to: settingsFile)
        _ = await harness.provider.perform(.ownNotifications(true))
        let config = try read(configFile)
        XCTAssertEqual(config["port"] as? Int, 47600)
        XCTAssertEqual(config["token"] as? String, "abc")
        XCTAssertNotNil(config["statusLine"])
        let mode = try FileManager.default.attributesOfItem(atPath: configFile.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func test_C7_givingBackWithNothingSavedChangesNothing() async throws {
        try write(["preferredNotifChannel": "notifications_disabled"], to: settingsFile)
        let result = await harness.provider.perform(.ownNotifications(false))
        XCTAssertEqual(result, .done)
        XCTAssertEqual(try read(settingsFile)["preferredNotifChannel"] as? String, "notifications_disabled")
    }

    func test_C7_theProviderReportsThatClaudeCodeStoppedNotifying() async throws {
        try write([:], to: settingsFile)
        try await harness.start()
        try await harness.waitFor("agentNotifies(true)") { $0.contains { $0.kind == .agentNotifies(true) } }
        _ = await harness.provider.perform(.ownNotifications(true))
        try await harness.waitFor("agentNotifies(false)") { $0.contains { $0.kind == .agentNotifies(false) } }
    }

    /// The busy day with Claude Code's own notices on: Halo posts none. With them off, Halo posts the needs-you notices.
    func test_R4_haloPostsNoNoticeWhileClaudeCodeNotifies() throws {
        let day = try FixtureProvider.load(Fixture.root.appending(path: "Fixtures/logs/busy-day.jsonl"))
        let agentOn = day.map { event in
            event.kind == .agentNotifies(false) ? Event(id: event.id, at: event.at, provider: event.provider, subject: event.subject, kind: .agentNotifies(true)) : event
        }
        XCTAssertEqual(notices(after: agentOn), [])
        XCTAssertFalse(notices(after: day).filter { $0 == .needsYou }.isEmpty)
    }

    func notices(after events: [Event]) -> [NoticeKind] {
        var world = World(at: .distantPast)
        var kinds: [NoticeKind] = []
        for event in events {
            let (next, effects) = HaloKit.reduce(world, event)
            world = next
            kinds += effects.compactMap { effect in
                guard case .notify(let notice) = effect else { return nil }
                return notice.kind
            }
        }
        return kinds
    }
}
