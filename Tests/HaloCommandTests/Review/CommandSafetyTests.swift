import Foundation
import HaloKit
import XCTest

@testable import halo

/// Review findings 01, 04, 15 and 16 on the halo command. Every test runs in a sandbox home folder.
final class CommandSafetyTests: XCTestCase {
    static let retired = "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
    static let renewed = "9e8d7c6b5a4f30211203f4a5b6c7d8e99e8d7c6b5a4f30211203f4a5b6c7d8e9"

    /// A sandbox after setup: the three steps applied, the app installed.
    private func installed() throws -> Rig {
        let rig = try Rig()
        try rig.sandbox.copy("2f/settings-applied.json", to: rig.sandbox.paths.claudeSettings)
        try rig.sandbox.copy("2f/config.json", to: rig.sandbox.paths.config)
        _ = try rig.sandbox.installApp()
        return rig
    }

    private func text(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    // MARK: - 15

    /// After New token and before the hooks step ran again, every entry carries the retired token.
    func test_review15_uninstallRemovesTheEntriesOfRetiredTokens() throws {
        let rig = try installed()
        let paths = rig.sandbox.paths
        let stale = try text(paths.claudeSettings).replacingOccurrences(of: Fixture.token, with: Self.retired)
        try Data(stale.utf8).write(to: paths.claudeSettings)
        var config = try Fixture.fields("2f/config.json")
        config["token"] = .string(Self.renewed)
        config["retired"] = .array([.string(Self.retired)])
        try rig.sandbox.write(config, to: paths.config)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertFalse(try text(paths.claudeSettings).contains(Self.retired), "no entry of the retired token is left")
        XCTAssertEqual(try rig.sandbox.settings(), try Fixture.fields("2f/settings-before.json"))
        XCTAssertTrue(rig.captured.out.contains("Removed Halo's hook entries from ~/.claude/settings.json."))
    }

    func test_review15_anEmptyRetiredTokenRemovesNoEntryOfThePerson() throws {
        let rig = try installed()
        let paths = rig.sandbox.paths
        var settings = try rig.sandbox.settings()
        let mine = JSONValue.object(["type": .string("http"), "url": .string("http://127.0.0.1:9000/h/")])
        settings["hooks"] = .object(["Stop": .array([.object(["hooks": .array([mine])])])])
        try rig.sandbox.write(settings, to: paths.claudeSettings)
        var config = try Fixture.fields("2f/config.json")
        config["retired"] = .array([.string("")])
        try rig.sandbox.write(config, to: paths.config)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try rig.sandbox.settings()["hooks"], settings["hooks"])
    }

    // MARK: - 16

    func test_review16_setupNotificationsAsksHaloToOwnTheNotifications() throws {
        let rig = try Rig()
        let hub = try rig.serve(try Fixture.world("busy"))

        XCTAssertEqual(rig.run("setup", "notifications"), 0)

        XCTAssertEqual(hub.intents, [.set(Setting(key: "notifications.owner", value: .text("halo")))])
        XCTAssertEqual(rig.captured.err, [])
    }

    func test_review16_setupOfTheOtherStepsStillTurnsTheirSwitchOn() throws {
        let rig = try Rig()
        let hub = try rig.serve(try Fixture.world("busy"))

        XCTAssertEqual(rig.run("setup", "hooks"), 0)
        XCTAssertEqual(rig.run("setup", "statusLine"), 0)

        XCTAssertEqual(hub.intents, [
            .set(Setting(key: "setup.claude-code/hooks", value: .bool(true))),
            .set(Setting(key: "setup.claude-code/statusLine", value: .bool(true))),
        ])
    }

    // MARK: - 01 and 04: the halo command never writes over what it cannot read back

    func test_review01_uninstallRefusesSettingsThatAreNotPlainJSON() throws {
        let applied = try text(Fixture.url("2f/settings-applied.json"))
        let flawed = [
            applied.replacingOccurrences(of: "\"timeout\": 7,", with: "\"timeout\": 7, // seven seconds"),
            applied.replacingOccurrences(of: "\"timeout\": 605,", with: "\"timeout\": 605,,"),
            String(applied.dropLast(2)) + ",\n}\n",
            "{\"model\": \"opus\", \"model\": \"haiku\", " + applied.dropFirst(),
        ]
        for text in flawed {
            let rig = try installed()
            try Data(text.utf8).write(to: rig.sandbox.paths.claudeSettings)

            XCTAssertEqual(rig.run("uninstall"), 1)

            XCTAssertEqual(try self.text(rig.sandbox.paths.claudeSettings), text)
            XCTAssertTrue(rig.captured.err.contains { $0.contains("does not parse") }, "\(rig.captured.err)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: rig.sandbox.paths.apps[0].path), "nothing else changed")
        }
    }

    func test_review01_uninstallKeepsAByteOrderMark() throws {
        let rig = try installed()
        let mark = Data([0xEF, 0xBB, 0xBF])
        let file = rig.sandbox.paths.claudeSettings
        try (mark + Data(contentsOf: file)).write(to: file)

        XCTAssertEqual(rig.run("uninstall"), 0)

        let written = try Data(contentsOf: file)
        XCTAssertEqual(written.prefix(3), mark)
        let fields = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: written.dropFirst(3)).object)
        XCTAssertEqual(fields, try Fixture.fields("2f/settings-before.json"))
    }

    func test_review04_uninstallRefusesAReadOnlySettingsFile() throws {
        let rig = try installed()
        let file = rig.sandbox.paths.claudeSettings
        let before = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }

        XCTAssertEqual(rig.run("uninstall"), 1)

        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertTrue(rig.captured.err.contains { $0.contains("read-only") }, "\(rig.captured.err)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: rig.sandbox.paths.apps[0].path), "nothing else changed")
        XCTAssertEqual(rig.fake.runs, [], "the app was not stopped")
    }

    func test_review04_uninstallKeepsTheModeOfALinkedSettingsFile() throws {
        let rig = try installed()
        let file = rig.sandbox.paths.claudeSettings
        let dotfile = rig.sandbox.root.appending(path: "dotfiles/settings.json")
        try FileManager.default.createDirectory(at: dotfile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: dotfile)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dotfile.path)
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "../dotfiles/settings.json")

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: file.path), "../dotfiles/settings.json")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: dotfile.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try rig.sandbox.settings(), try Fixture.fields("2f/settings-before.json"))
    }
}
