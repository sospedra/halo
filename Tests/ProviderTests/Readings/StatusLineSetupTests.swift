import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// Setup step 2: the status line tap. Every test runs on a temporary settings file and config file.
final class StatusLineSetupTests: XCTestCase {
    var folder: URL!
    var setup: StatusLineSetup!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "statusline-setup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        setup = StatusLineSetup(settingsFile: folder.appending(path: ".claude/settings.json"), configFile: HaloConfig.file(home: folder))
        setup.port = 47_811
        setup.token = "tok3n"
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func json(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func writeSettings(_ object: [String: Any]) throws {
        try FileManager.default.createDirectory(at: setup.settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: setup.settingsFile)
    }

    func statusLine() throws -> [String: Any]? {
        try json(setup.settingsFile)["statusLine"] as? [String: Any]
    }

    func test_C8_stepSavesTheCommandAndPointsStatusLineAtHalo() throws {
        try writeSettings(["model": "opus", "statusLine": ["type": "command", "command": "~/bin/my-line.sh", "padding": 1]])
        let step = try XCTUnwrap(setup.step())

        try setup.apply(step)

        let folder = setup.configFile.deletingLastPathComponent().path
        XCTAssertEqual(try statusLine()?["command"] as? String, "halo statusline --data \"\(folder)\"", "no helper named: the bare command")
        XCTAssertEqual(try statusLine()?["padding"] as? Int, 1)
        XCTAssertEqual(try json(setup.settingsFile)["model"] as? String, "opus")
        let config = try json(setup.configFile)
        XCTAssertEqual((config["statusLine"] as? [String: Any])?["command"] as? String, "~/bin/my-line.sh")
        XCTAssertEqual(config["port"] as? Int, 47_811)
        XCTAssertEqual(config["token"] as? String, "tok3n")
        let mode = try FileManager.default.attributesOfItem(atPath: setup.configFile.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertNil(setup.step(), "an applied step is not listed again")
    }

    func test_C8_revertedStepRestoresTheSavedCommand() throws {
        let mine: [String: Any] = ["type": "command", "command": "~/bin/my-line.sh", "padding": 1]
        try writeSettings(["statusLine": mine])
        let step = try XCTUnwrap(setup.step())
        try setup.apply(step)

        try setup.apply(step.reverted)

        XCTAssertEqual(try statusLine() as NSDictionary?, mine as NSDictionary)
        XCTAssertNil(try json(setup.configFile)["statusLine"])
        XCTAssertNotNil(setup.step())
    }

    func test_C8_revertWithNoSavedCommandRemovesTheKey() throws {
        try writeSettings(["theme": "dark"])
        let step = try XCTUnwrap(setup.step())
        try setup.apply(step)
        try setup.apply(step)

        try setup.apply(step.reverted)

        XCTAssertNil(try statusLine())
        XCTAssertEqual(try json(setup.settingsFile)["theme"] as? String, "dark")
    }

    func test_C8_revertKeepsAStatusLineChangedByHand() throws {
        let step = try XCTUnwrap(setup.step())
        try setup.apply(step)
        try writeSettings(["statusLine": ["type": "command", "command": "~/bin/newer.sh"]])

        try setup.apply(step.reverted)

        XCTAssertEqual(try statusLine()?["command"] as? String, "~/bin/newer.sh")
    }

    func test_C8_newPortListsTheStepAgain() throws {
        try setup.apply(try XCTUnwrap(setup.step()))
        setup.port = 47_812

        XCTAssertNotNil(setup.step())
    }

    /// Gap 1 of WP-3J: the step runs the halo command inside Halo.app by its absolute path, quoted, with the data
    /// folder, so the status line works with no halo on PATH and reads the config of the app that wrote it.
    func test_statusLineStepWritesTheHelperPathAndDataFolder() throws {
        let data = folder.appending(path: "Application Support/Halo-dev")
        let helper = try echoingHelper(at: folder.appending(path: "My Apps/Halo.app/Contents/Helpers/halo"))
        setup = StatusLineSetup(settingsFile: setup.settingsFile, configFile: data.appending(path: "config.json"))
        setup.port = 47_601
        setup.token = "d3v"
        setup.helper = helper
        try writeSettings(["statusLine": ["type": "command", "command": "~/bin/my-line.sh"]])

        try setup.apply(try XCTUnwrap(setup.step()))

        let command = try XCTUnwrap(statusLine()?["command"] as? String)
        XCTAssertEqual(command, "\"\(helper.path)\" statusline --data \"\(data.path)\"")
        XCTAssertEqual(try sh(command), ["statusline", "--data", data.path], "sh keeps each path in one word")
        let config = try json(setup.configFile)
        XCTAssertEqual((config["statusLine"] as? [String: Any])?["command"] as? String, "~/bin/my-line.sh")
        XCTAssertEqual(config["port"] as? Int, 47_601)
        XCTAssertNil(setup.step())
    }

    /// Older forms of the tap still count as Halo's: they list the step again, keep the saved command, and revert.
    func test_C8_olderTapFormsUpgradeAndRevert() throws {
        setup.helper = URL(filePath: "/Applications/Halo.app/Contents/Helpers/halo")
        for older in ["halo statusline", "/usr/local/bin/halo statusline", "'/Applications/Halo.app/Contents/Helpers/halo' statusline --dev"] {
            try writeSettings(["statusLine": ["type": "command", "command": older]])
            try HaloConfigFile.write(["port": 47_811, "token": "tok3n", "statusLine": ["type": "command", "command": "~/bin/mine.sh"]], to: setup.configFile)
            let step = try XCTUnwrap(setup.step(), older)

            try setup.apply(step)
            XCTAssertEqual(try statusLine()?["command"] as? String, setup.command, older)
            XCTAssertEqual((try json(setup.configFile)["statusLine"] as? [String: Any])?["command"] as? String, "~/bin/mine.sh", older)
            try writeSettings(["statusLine": ["type": "command", "command": older]])
            try setup.apply(step.reverted)
            XCTAssertEqual(try statusLine()?["command"] as? String, "~/bin/mine.sh", older)
        }
    }

    /// A halo command that prints each argument on its own line.
    func echoingHelper(at url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nprintf '%s\\n' \"$@\"\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    /// Runs a command line through sh, as Claude Code runs the status line, and returns its output lines.
    func sh(_ command: String) throws -> [String] {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardOutput = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text.split(separator: "\n").map(String.init)
    }

    func test_C8_otherStepIsRefused() {
        XCTAssertThrowsError(try setup.apply(SetupStep(id: "hooks", title: "", change: "")))
    }
}

/// The model table: context windows and prices.
final class ModelTableTests: XCTestCase {
    func test_C8_modelIdsWithSuffixesFindTheirEntry() {
        XCTAssertEqual(Models.entry(for: "claude-opus-5-5[1m]")?.id, "claude-opus-5-5")
        XCTAssertEqual(Models.entry(for: "claude-opus-5")?.id, "claude-opus-5")
        XCTAssertEqual(Models.entry(for: "claude-haiku-4-5-20251001")?.window, 200_000)
        XCTAssertNil(Models.entry(for: "claude-opus-55"))
        XCTAssertNil(Models.entry(for: "<synthetic>"))
    }

    func test_C8_costIsTokensTimesPrices() {
        let usage = TokenCount(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000, cacheWrite: 1_000_000)

        XCTAssertEqual(Models.cost(of: usage, model: "claude-sonnet-5-5"), Decimal(string: "14.6"))
        XCTAssertEqual(Models.context(of: TokenCount(input: 100_000, output: 5, cacheRead: 50_000), model: "claude-haiku-4-5"), 0.75)
        XCTAssertEqual(Models.context(of: TokenCount(input: 900_000, output: 0, cacheRead: 900_000), model: "claude-haiku-4-5"), 1)
    }
}

/// Writes a config file for a test.
enum HaloConfigFile {
    static func write(_ object: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: url)
    }
}
