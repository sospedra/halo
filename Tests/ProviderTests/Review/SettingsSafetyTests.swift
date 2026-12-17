import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// Review findings 01, 04, 07, 14 and 17: Halo never loses a byte of the person's settings.json or status line.
/// Every test runs on a temporary home folder.
final class SettingsSafetyTests: XCTestCase {
    var harness: ProviderHarness!

    override func setUpWithError() throws {
        harness = try ProviderHarness(ProviderHarness.Setup(offsets: true))
    }

    override func tearDown() async throws {
        await harness.stop()
    }

    var settingsFile: URL { harness.paths.settingsFile }
    var configFile: URL { harness.folder.appending(path: "config.json") }

    func put(_ text: String, at url: URL) throws {
        try ProviderHarness.write(Data(text.utf8), to: url)
    }

    func hooksStep() async throws -> SetupStep {
        let steps = await harness.provider.setupSteps()
        return try XCTUnwrap(steps.first { $0.id == "hooks" })
    }

    func fields(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    // MARK: - 01: a file strict JSON rejects is never replaced

    static let unreadable: [(text: String, reason: String)] = [
        ("{\n  // my model\n  \"model\": \"opus\"\n}\n", "line 2 has a comment"),
        ("{\n  \"model\": \"opus\" /* mine */\n}\n", "line 2 has a comment"),
        ("{\n  \"model\": \"opus\",\n}\n", "line 3 has a comma before a closing bracket"),
        ("{\"permissions\": {\"allow\": [\"Bash\",]}}", "line 1 has a comma before a closing bracket"),
        ("{\n  \"model\": \"opus\",\n  \"env\": {\"A\": \"", "ends early"),
        ("", "ends early"),
        ("{\"model\": \"opus\", \"model\": \"haiku\"}", "repeats the key \"model\""),
        ("{\"model\": \"opus\"} {\"theme\": \"dark\"}", "line 1 has text after the end of the JSON"),
        ("[\"opus\"]", "does not hold one JSON object"),
        ("{\"cleanupPeriodDays\": 123456789012345678901}", "line 1 has a number"),
    ]

    func test_review01_hooksStepRefusesAFileItCannotReadBackAndKeepsEveryByte() async throws {
        for (text, reason) in Self.unreadable {
            try put(text, at: settingsFile)
            let step = try await hooksStep()

            do {
                try await harness.provider.apply(step)
                XCTFail("the hooks step wrote over: \(text)")
            } catch {
                let message = error.localizedDescription
                XCTAssertTrue(message.contains(reason), "\(message) should name: \(reason)")
                XCTAssertTrue(message.contains("settings.json"), message)
                XCTAssertFalse(message.contains("\n"), "the setup step shows one line")
            }
            XCTAssertEqual(String(decoding: try Data(contentsOf: settingsFile), as: UTF8.self), text)
        }
    }

    func test_review01_statusLineStepRefusesACommentedFileAndKeepsEveryByte() throws {
        let text = "{\n  // my line\n  \"statusLine\": {\"type\": \"command\", \"command\": \"~/bin/line.sh\"}\n}\n"
        try put(text, at: settingsFile)
        var setup = StatusLineSetup(settingsFile: settingsFile, configFile: configFile)
        setup.port = 47_811
        setup.token = harness.token
        let step = try XCTUnwrap(setup.step())

        XCTAssertThrowsError(try setup.apply(step)) { error in
            XCTAssertTrue(error.localizedDescription.contains("line 2 has a comment"), error.localizedDescription)
        }
        XCTAssertEqual(String(decoding: try Data(contentsOf: settingsFile), as: UTF8.self), text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: configFile.path), "nothing is saved for a step that did not apply")
    }

    func test_review01_givingNotificationsBackRefusesABrokenFileAndKeepsTheSavedCopy() async throws {
        try put(#"{"preferredNotifChannel": "iterm2", "model": "opus"}"#, at: settingsFile)
        try await harness.start()
        try await harness.provider.apply(try await hooksStep())
        try await harness.waitFor("hooked") { $0.last { $0.kind.name == "providerChanged" }?.kind == .providerChanged("hooked") }
        let taken = await harness.provider.perform(.ownNotifications(true))
        XCTAssertEqual(taken, .done)
        let owned = try Data(contentsOf: settingsFile)
        let halfSaved = owned.prefix(owned.count / 2)
        try halfSaved.write(to: settingsFile)

        let result = await harness.provider.perform(.ownNotifications(false))

        guard case .refused(let reason) = result else { return XCTFail("got \(result)") }
        XCTAssertTrue(reason.contains("ends early"), reason)
        XCTAssertEqual(try Data(contentsOf: settingsFile), halfSaved)
        let saved = try XCTUnwrap(fields(Data(contentsOf: configFile))["notifications"] as? [String: Any])
        XCTAssertEqual(saved["preferredNotifChannel"] as? String, "iterm2", "a later Retry can still give them back")
    }

    func test_review01_aByteOrderMarkAndUnknownKeysSurviveTheHooksStep() async throws {
        let mark = Data([0xEF, 0xBB, 0xBF])
        let text = #"{"model": "opus", "futureKey": {"deep": [1, 2.5, "x", null, true]}, "ratio": 0.1}"#
        try ProviderHarness.write(mark + Data(text.utf8), to: settingsFile)

        try await harness.provider.apply(try await hooksStep())

        let written = try Data(contentsOf: settingsFile)
        XCTAssertEqual(written.prefix(3), mark, "the byte order mark stays")
        let after = try fields(written.dropFirst(3))
        let before = try fields(Data(text.utf8))
        XCTAssertNotNil(after["hooks"])
        for key in before.keys { XCTAssertEqual(after[key] as? NSObject, before[key] as? NSObject, key) }
    }

    // MARK: - 04: a link stays a link, and the file keeps its mode

    func test_review04_aLinkedSettingsFileStaysALinkAndKeepsItsTargetMode() async throws {
        let dotfiles = harness.folder.appending(path: "dotfiles")
        for (index, relative) in [false, true].enumerated() {
            let target = dotfiles.appending(path: "settings-\(index).json")
            try put(#"{"model": "opus"}"#, at: target)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            try? FileManager.default.removeItem(at: settingsFile)
            let destination = relative ? "../dotfiles/\(target.lastPathComponent)" : target.path
            try FileManager.default.createSymbolicLink(atPath: settingsFile.path, withDestinationPath: destination)

            try await harness.provider.apply(try await hooksStep())

            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: settingsFile.path), destination)
            XCTAssertEqual(try mode(target), 0o600, destination)
            let written = try fields(Data(contentsOf: target))
            XCTAssertEqual(written["model"] as? String, "opus")
            XCTAssertNotNil(written["hooks"])
        }
    }

    func test_review04_aReadOnlySettingsFileIsRefusedAndKeepsEveryByte() async throws {
        let text = #"{"model": "opus"}"#
        try put(text, at: settingsFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: settingsFile.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: settingsFile.path) }

        do {
            try await harness.provider.apply(try await hooksStep())
            XCTFail("the hooks step wrote over a read-only file")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("read-only"), error.localizedDescription)
        }
        XCTAssertEqual(String(decoding: try Data(contentsOf: settingsFile), as: UTF8.self), text)
        XCTAssertEqual(try mode(settingsFile), 0o444)
    }

    // MARK: - One edit: a change another program makes between Halo's read and its write is kept

    /// Another program's write of settings.json: it sets `key` to `value(fields)` and keeps every other key.
    static func otherProgram(_ key: String, _ value: @escaping @Sendable ([String: Any]) -> Any?) -> @Sendable (URL) -> Void {
        { url in
            guard url.lastPathComponent == "settings.json", let data = try? Data(contentsOf: url),
                  var fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let next = value(fields) else { return }
            fields[key] = next
            try? JSONSerialization.data(withJSONObject: fields).write(to: url)
        }
    }

    func test_hooksStepMergesAChangeMadeDuringTheEdit() async throws {
        try put(#"{"model": "opus"}"#, at: settingsFile)
        let step = try await hooksStep()
        let theme = Self.otherProgram("theme") { $0["theme"] == nil ? "dark" : nil }

        try await SettingsEditWatch.$afterRead.withValue(theme) {
            try await harness.provider.apply(step)
        }

        let written = try fields(Data(contentsOf: settingsFile))
        XCTAssertEqual(written["theme"] as? String, "dark", "the other program's change stays")
        XCTAssertEqual(written["model"] as? String, "opus")
        let hooks = await harness.provider.setupSteps()
        XCTAssertFalse(hooks.contains { $0.id == "hooks" }, "Halo's entries are in: \(written.keys.sorted())")
    }

    func test_hooksStepRefusesAFileThatKeepsChangingAndKeepsTheOtherWrites() async throws {
        try put(#"{"model": "opus"}"#, at: settingsFile)
        let step = try await hooksStep()
        let counter = Self.otherProgram("count") { (($0["count"] as? Int) ?? 0) + 1 }

        do {
            try await SettingsEditWatch.$afterRead.withValue(counter) {
                try await harness.provider.apply(step)
            }
            XCTFail("the hooks step wrote over a file that kept changing")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("settings.json"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("Retry"), error.localizedDescription)
            XCTAssertFalse(error.localizedDescription.contains("\n"))
        }
        let written = try fields(Data(contentsOf: settingsFile))
        XCTAssertNil(written["hooks"])
        XCTAssertGreaterThan(written["count"] as? Int ?? 0, 1, "Halo read again after the first change")
        XCTAssertEqual(written["model"] as? String, "opus")
    }

    func test_statusLineStepMergesAChangeMadeDuringTheEdit() throws {
        try put(#"{"statusLine": {"type": "command", "command": "~/bin/line.sh"}}"#, at: settingsFile)
        var setup = StatusLineSetup(settingsFile: settingsFile, configFile: configFile)
        setup.port = 47_811
        setup.token = harness.token
        let step = try XCTUnwrap(setup.step())
        let theme = Self.otherProgram("theme") { $0["theme"] == nil ? "dark" : nil }

        try SettingsEditWatch.$afterRead.withValue(theme) { try setup.apply(step) }

        let written = try fields(Data(contentsOf: settingsFile))
        XCTAssertEqual(written["theme"] as? String, "dark")
        XCTAssertEqual((written["statusLine"] as? [String: Any])?["command"] as? String, setup.command)
        let saved = try fields(Data(contentsOf: configFile))["statusLine"] as? [String: Any]
        XCTAssertEqual(saved?["command"] as? String, "~/bin/line.sh")
    }

    // MARK: - 07: the give-back never depends on the link

    func test_review07_aHooklessProviderStillGivesNotificationsBack() async throws {
        try put(#"{"preferredNotifChannel": "notifications_disabled", "inputNeededNotifEnabled": false, "model": "opus"}"#, at: settingsFile)
        try put(#"{"notifications": {"preferredNotifChannel": "iterm2", "inputNeededNotifEnabled": true}}"#, at: configFile)
        XCTAssertFalse(harness.provider.capabilities.contains(.notifications), "no hooks")

        let result = await harness.provider.perform(.ownNotifications(false))

        XCTAssertEqual(result, .done)
        let settings = try fields(Data(contentsOf: settingsFile))
        XCTAssertEqual(settings["preferredNotifChannel"] as? String, "iterm2")
        XCTAssertEqual(settings["inputNeededNotifEnabled"] as? Bool, true)
        XCTAssertEqual(settings["model"] as? String, "opus")
        XCTAssertNil(try fields(Data(contentsOf: configFile))["notifications"])
    }

    func test_review07_aHooklessProviderStillDoesNotTakeNotifications() async throws {
        let text = #"{"preferredNotifChannel": "iterm2"}"#
        try put(text, at: settingsFile)

        let result = await harness.provider.perform(.ownNotifications(true))

        XCTAssertEqual(result, .unsupported)
        XCTAssertEqual(String(decoding: try Data(contentsOf: settingsFile), as: UTF8.self), text)
    }
}

/// Review findings 14 and 17: the status line step keeps the person's command and writes only a tap that stays.
final class StatusLineSafetyTests: XCTestCase {
    var folder: URL!
    var setup: StatusLineSetup!
    let mine: [String: Any] = ["type": "command", "command": "~/bin/my-line.sh", "padding": 1]

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "review-tap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        setup = StatusLineSetup(settingsFile: folder.appending(path: ".claude/settings.json"), configFile: folder.appending(path: "data/config.json"))
        setup.port = 47_811
        setup.token = "tok3n"
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func writeSettings(_ object: [String: Any]) throws {
        try ProviderHarness.write(try JSONSerialization.data(withJSONObject: object), to: setup.settingsFile)
    }

    func statusLine() throws -> NSDictionary? {
        let settings = try JSONSerialization.jsonObject(with: Data(contentsOf: setup.settingsFile)) as? [String: Any]
        return settings?["statusLine"] as? NSDictionary
    }

    func savedCommand() throws -> String? {
        let config = try JSONSerialization.jsonObject(with: Data(contentsOf: setup.configFile)) as? [String: Any]
        return (config?["statusLine"] as? [String: Any])?["command"] as? String
    }

    /// A halo command at a path, as a copy of Halo.app carries it.
    func helper(at url: URL) throws -> URL {
        try ProviderHarness.write(Data("#!/bin/sh\nexit 0\n".utf8), to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    // MARK: - 14

    func test_review14_restoringTheTapAfterAHandRemovalKeepsTheSavedCommand() throws {
        try writeSettings(["model": "opus", "statusLine": mine])
        try setup.apply(try XCTUnwrap(setup.step()))
        try writeSettings(["model": "opus"])
        let banner = try XCTUnwrap(setup.step(), "the step is listed again: a banner offers to restore it")

        try setup.apply(banner)

        XCTAssertEqual(try savedCommand(), "~/bin/my-line.sh")
        try setup.apply(banner.reverted)
        XCTAssertEqual(try statusLine(), mine as NSDictionary)
    }

    func test_review14_aNewCommandOfThePersonReplacesTheSavedCopy() throws {
        try writeSettings(["statusLine": mine])
        try setup.apply(try XCTUnwrap(setup.step()))
        let newer: [String: Any] = ["type": "command", "command": "~/bin/newer.sh"]
        try writeSettings(["statusLine": newer])

        try setup.apply(try XCTUnwrap(setup.step()))

        XCTAssertEqual(try savedCommand(), "~/bin/newer.sh")
    }

    // MARK: - 17

    func test_review17_aTranslocatedCopyDoesNotWriteTheTap() throws {
        let app = folder.appending(path: "private/var/folders/xy/T/AppTranslocation/5A1B/d/Halo.app")
        setup.helper = try helper(at: app.appending(path: "Contents/Helpers/halo"))
        try writeSettings(["statusLine": mine])
        let before = try Data(contentsOf: setup.settingsFile)

        XCTAssertThrowsError(try setup.apply(try XCTUnwrap(setup.step()))) { error in
            XCTAssertTrue(error.localizedDescription.contains("Applications"), error.localizedDescription)
            XCTAssertFalse(error.localizedDescription.contains("\n"))
        }
        XCTAssertEqual(try Data(contentsOf: setup.settingsFile), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: setup.configFile.path))
    }

    /// The system volume is read-only on every Mac this build supports, as a disk image is.
    func test_review17_aCopyOnAReadOnlyVolumeDoesNotWriteTheTap() throws {
        setup.helper = URL(filePath: "/usr/bin/true")
        try writeSettings(["statusLine": mine])
        let before = try Data(contentsOf: setup.settingsFile)

        XCTAssertThrowsError(try setup.apply(try XCTUnwrap(setup.step()))) { error in
            XCTAssertTrue(error.localizedDescription.contains("Applications"), error.localizedDescription)
        }
        XCTAssertEqual(try Data(contentsOf: setup.settingsFile), before)
    }

    func test_review17_anInstalledCopyWritesTheTap() throws {
        setup.helper = try helper(at: folder.appending(path: "Applications/Halo.app/Contents/Helpers/halo"))
        try writeSettings(["statusLine": mine])

        try setup.apply(try XCTUnwrap(setup.step()))

        XCTAssertEqual(try statusLine()?["command"] as? String, setup.command)
        XCTAssertEqual(try savedCommand(), "~/bin/my-line.sh")
    }
}
