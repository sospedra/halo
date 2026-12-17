import Foundation
import HaloKit
import XCTest

@testable import halo

final class UninstallTests: XCTestCase {
    /// A sandbox after setup: all three steps applied, the app installed and linked, data in place.
    private func installed() throws -> Rig {
        let rig = try Rig()
        let paths = rig.sandbox.paths
        try rig.sandbox.copy("2f/settings-applied.json", to: paths.claudeSettings)
        try rig.sandbox.copy("2f/config.json", to: paths.config)
        let app = try rig.sandbox.installApp()
        try FileManager.default.createSymbolicLink(at: paths.link, withDestinationURL: app.appending(path: "Contents/Helpers/halo"))
        return rig
    }

    func test_uninstallRevertsTheSetupSteps() throws {
        let rig = try installed()

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try rig.sandbox.settings(), try Fixture.fields("2f/settings-before.json"))
        XCTAssertTrue(rig.captured.out.contains("Removed Halo's hook entries from ~/.claude/settings.json."))
        XCTAssertTrue(rig.captured.out.contains("Restored your status line command."))
        XCTAssertTrue(rig.captured.out.contains("Restored Claude Code's notification settings."))
    }

    /// Halo's entries are its own on any port: an uninstall right after an update finds them on the former port.
    func test_uninstallRemovesHalosEntriesOnAFormerPort() throws {
        let rig = try installed()
        let file = rig.sandbox.paths.claudeSettings
        let applied = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        try Data(applied.replacingOccurrences(of: "127.0.0.1:4256/", with: "127.0.0.1:47601/").utf8).write(to: file)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try rig.sandbox.settings(), try Fixture.fields("2f/settings-before.json"))
        XCTAssertTrue(rig.captured.out.contains("Removed Halo's hook entries from ~/.claude/settings.json."))
    }

    func test_uninstallKeepsALinkedSettingsFileALink() throws {
        let rig = try installed()
        let settings = rig.sandbox.paths.claudeSettings
        let dotfile = rig.sandbox.root.appending(path: "dotfiles-settings.json")
        try FileManager.default.moveItem(at: settings, to: dotfile)
        try FileManager.default.createSymbolicLink(at: settings, withDestinationURL: dotfile)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: settings.path), dotfile.path)
        XCTAssertEqual(try rig.sandbox.settings(), try Fixture.fields("2f/settings-before.json"))
    }

    func test_uninstallRemovesTheAppAndTheLinkAndKeepsTheData() throws {
        let rig = try installed()
        let paths = rig.sandbox.paths

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.apps[0].path))
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: paths.link.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.config.path))
        XCTAssertEqual(rig.captured.out.last, "Kept Halo's data in ~/data. Delete that folder to remove it too.")
    }

    func test_uninstallStopsTheLaunchAgentAndTheRunningApp() throws {
        let rig = try installed()
        let app = rig.sandbox.paths.apps[0]

        XCTAssertEqual(rig.run("uninstall"), 0)

        let pattern = "^" + app.appending(path: "Contents/MacOS/Halo").path.replacingOccurrences(of: ".", with: "\\.") + "( |$)"
        XCTAssertEqual(rig.fake.runs, [
            Run(program: URL(filePath: "/bin/launchctl"), arguments: ["bootout", "gui/\(getuid())/me.sospedra.halo.agent"]),
            Run(program: URL(filePath: "/usr/bin/pkill"), arguments: ["-f", pattern]),
        ])
    }

    func test_uninstallAsksTheRunningAppToDropItsLoginItem() throws {
        let rig = try installed()
        let hub = try rig.serve(try Fixture.world("busy"))

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(hub.intents, [.set(Setting(key: "general.openAtLogin", value: .bool(false)))])
        XCTAssertEqual(hub.from, [SurfaceID(raw: "cli")])
        XCTAssertTrue(rig.captured.out.contains("Asked Halo to remove its login item."))
    }

    func test_uninstallPurgeAlsoRemovesTheData() throws {
        let rig = try installed()

        XCTAssertEqual(rig.run("uninstall", "--purge"), 0)

        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.sandbox.paths.dataFolder.path))
        XCTAssertEqual(rig.captured.out.last, "Removed ~/data.")
    }

    func test_uninstallLeavesAnotherAppAndAnotherHaloCommand() throws {
        let rig = try Rig()
        let paths = rig.sandbox.paths
        try rig.sandbox.copy("2f/settings-before.json", to: paths.claudeSettings)
        let other = try rig.sandbox.installApp(id: "dev.example.other")
        let elsewhere = rig.sandbox.root.appending(path: "bin/halo")
        try Data().write(to: elsewhere)
        try FileManager.default.createSymbolicLink(at: paths.link, withDestinationURL: elsewhere)
        let before = try Data(contentsOf: paths.claudeSettings)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: paths.link.path), elsewhere.path)
        XCTAssertEqual(try Data(contentsOf: paths.claudeSettings), before)
        XCTAssertEqual(rig.fake.runs, [], "no app of Halo's runs, so nothing is stopped")
    }

    func test_uninstallChangesNothingWhenSettingsDoNotParse() throws {
        let rig = try installed()
        try Data("{ not json".utf8).write(to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("uninstall", "--purge"), 1)

        XCTAssertTrue(FileManager.default.fileExists(atPath: rig.sandbox.paths.apps[0].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: rig.sandbox.paths.config.path))
        XCTAssertEqual(rig.fake.runs, [])
    }

    /// Another program writes settings.json between the uninstall's read and its write.
    private static func otherProgram(_ key: String, _ value: @escaping @Sendable (JSONValue?) -> JSONValue?) -> @Sendable (URL) -> Void {
        { url in
            guard let data = try? Data(contentsOf: url), var fields = (try? JSONDecoder().decode(JSONValue.self, from: data))?.object,
                  let next = value(fields[key]) else { return }
            fields[key] = next
            try? JSONEncoder().encode(JSONValue.object(fields)).write(to: url)
        }
    }

    func test_uninstallKeepsAChangeMadeDuringItsEdit() throws {
        let rig = try installed()
        let theme = Self.otherProgram("theme") { $0 == nil ? .string("dark") : nil }

        let code = JSONFile.$afterRead.withValue(theme) { rig.run("uninstall") }

        XCTAssertEqual(code, 0, rig.captured.err.joined(separator: "\n"))
        var expected = try Fixture.fields("2f/settings-before.json")
        expected["theme"] = .string("dark")
        XCTAssertEqual(try rig.sandbox.settings(), expected, "the other program's change stays and Halo's changes are out")
        XCTAssertTrue(rig.captured.out.contains("Removed Halo's hook entries from ~/.claude/settings.json."))
    }

    func test_uninstallStopsWhenSettingsKeepChangingAndKeepsTheApp() throws {
        let rig = try installed()
        let counter = Self.otherProgram("count") { value in
            guard case .number(let count)? = value else { return .number(1) }
            return .number(count + 1)
        }

        let code = JSONFile.$afterRead.withValue(counter) { rig.run("uninstall") }

        XCTAssertEqual(code, 1)
        let settings = try rig.sandbox.settings()
        XCTAssertNotNil(settings["hooks"], "Halo wrote nothing over a file that kept changing")
        guard case .number(let count)? = settings["count"] else { return XCTFail("the other program's writes are lost") }
        XCTAssertGreaterThan(count, 1, "Halo read the file again after the first change")
        XCTAssertTrue(rig.captured.err.contains { $0.contains("settings.json kept changing") }, "\(rig.captured.err)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: rig.sandbox.paths.apps[0].path), "the app stays, so uninstall can run again")
    }

    func test_uninstallRevertsTheTapByTheHelperPathWithItsDataFolder() throws {
        let rig = try installed()
        var settings = try rig.sandbox.settings()
        let helper = rig.sandbox.paths.apps[0].appending(path: "Contents/Helpers/halo").path
        let command = "\"\(helper)\" statusline --data \"\(rig.sandbox.paths.dataFolder.path)\""
        settings["statusLine"] = .object(["type": .string("command"), "command": .string(command)])
        try rig.sandbox.write(settings, to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try rig.sandbox.settings(), try Fixture.fields("2f/settings-before.json"))
        XCTAssertTrue(rig.captured.out.contains("Restored your status line command."))
    }

    func test_uninstallKeepsAStatusLineSomeoneElseSet() throws {
        let rig = try installed()
        var settings = try rig.sandbox.settings()
        settings["statusLine"] = .object(["type": .string("command"), "command": .string("starship prompt")])
        try rig.sandbox.write(settings, to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try rig.sandbox.settings()["statusLine"]?["command"], .string("starship prompt"))
    }
}

/// `halo link`: the offer of § Install › The halo command. Every link goes into the sandbox's own ~/.local/bin.
final class LinkTests: XCTestCase {
    /// A sandbox whose Halo.app carries a copy of the built halo command.
    private func bundled() throws -> (rig: Rig, helper: URL) {
        let rig = try Rig()
        let helper = try rig.sandbox.installApp().appending(path: "Contents/Helpers/halo")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: try StatuslineTests.haloBinary(), to: helper)
        rig.helper = helper
        return (rig, helper)
    }

    /// Runs a program with no halo on PATH and returns what it printed.
    private func output(of program: URL, _ arguments: [String]) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardOutput = pipe
        try process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text
    }

    func test_linkCommandCreatesAWorkingLink() throws {
        let (rig, helper) = try bundled()
        let link = rig.sandbox.paths.link
        try FileManager.default.removeItem(at: link.deletingLastPathComponent())

        XCTAssertEqual(rig.run("link"), 0)

        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), helper.path)
        XCTAssertTrue(try output(of: link, ["--help"]).contains("statusline"), "the link runs the halo command")
        XCTAssertEqual(rig.captured.out, ["Linked ~/.local/bin/halo to \(helper.path)."])
        XCTAssertEqual(rig.run("link"), 0)
        XCTAssertEqual(rig.captured.out.last, "~/.local/bin/halo already links to \(helper.path).")
    }

    func test_linkCommandReplacesAnOlderHaloLink() throws {
        let (rig, helper) = try bundled()
        let link = rig.sandbox.paths.link
        let older = rig.sandbox.root.appending(path: "Old/Halo.app/Contents/Helpers/halo")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: older.path)

        XCTAssertEqual(rig.run("link"), 0)

        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), helper.path)
    }

    func test_linkCommandLeavesAnyOtherHaloInPlace() throws {
        let (rig, _) = try bundled()
        let link = rig.sandbox.paths.link
        let other = rig.sandbox.root.appending(path: "bin/halo")
        try Data("#!/bin/sh\n".utf8).write(to: other)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: other.path)

        XCTAssertEqual(rig.run("link"), 1)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), other.path)

        try FileManager.default.removeItem(at: link)
        try Data("mine".utf8).write(to: link)
        XCTAssertEqual(rig.run("link"), 1)
        XCTAssertEqual(try Data(contentsOf: link), Data("mine".utf8))
        XCTAssertEqual(rig.captured.err.last, "~/.local/bin/halo is not a link into Halo.app, so Halo left it in place. Move it away, then run halo link again.")
    }

    func test_linkCommandRunsOnlyFromHaloApp() throws {
        let rig = try Rig()
        rig.helper = rig.sandbox.root.appending(path: "bin/halo")

        XCTAssertEqual(rig.run("link"), 1)

        XCTAssertEqual(Link.found(at: rig.sandbox.paths.link), .nothing)
    }
}

final class CommandTests: XCTestCase {
    func test_haloOpensTheWindow() throws {
        let rig = try Rig()

        XCTAssertEqual(rig.run(), 0)
        XCTAssertEqual(rig.fake.runs, [Run(program: URL(filePath: "/usr/bin/open"), arguments: ["-b", "me.sospedra.halo"])])
    }

    func test_haloUpdateAsksTheRunningAppToInstallAnUpdateNow() throws {
        let rig = try Rig()
        let hub = try rig.serve(try Fixture.world("busy"))

        XCTAssertEqual(rig.run("update"), 0)

        let asked = Setting(key: "updates.checkNow", value: .number(rig.fake.now.timeIntervalSince1970))
        XCTAssertEqual(hub.intents, [.set(asked)])
        XCTAssertEqual(hub.from, [SurfaceID(raw: "cli")])
    }

    func test_haloUpdateFailsWhenHaloIsNotRunning() throws {
        let rig = try Rig()

        XCTAssertEqual(rig.run("update"), 1)
        XCTAssertEqual(rig.captured.err, ["Halo is not running. Start it with: halo"])
    }

    func test_haloSetupTurnsTheStepOnInTheApp() throws {
        let rig = try Rig()
        let hub = try rig.serve(try Fixture.world("busy"))

        XCTAssertEqual(rig.run("setup", "hooks"), 0)

        XCTAssertEqual(hub.intents, [.set(Setting(key: "setup.claude-code/hooks", value: .bool(true)))])
    }

    func test_unknownCommandPrintsTheUsage() throws {
        let rig = try Rig()

        XCTAssertEqual(rig.run("setup", "everything"), 2)
        XCTAssertEqual(rig.run("status", "--yaml"), 2)
        XCTAssertEqual(rig.captured.err.filter { $0.hasPrefix("Usage:") }.count, 2)
    }
}
