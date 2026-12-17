import Foundation
import HaloKit
import XCTest

@testable import halo

/// Review findings 01 and 04 on the halo command. Every test runs in a sandbox home folder.
final class CommandSafetyTests: XCTestCase {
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

    // MARK: - 01 and 04: the halo command never writes over what it cannot read back

    func test_review01_uninstallRefusesSettingsThatAreNotPlainJSON() throws {
        let applied = try text(Fixture.url("2f/settings-applied.json"))
        let flawed = [
            applied.replacingOccurrences(of: "\"timeout\": 2,", with: "\"timeout\": 2, // two seconds"),
            applied.replacingOccurrences(of: "\"timeout\": 600,", with: "\"timeout\": 600,,"),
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
