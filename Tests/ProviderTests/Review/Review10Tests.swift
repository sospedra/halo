import Darwin
import Foundation
import HaloClaudeCode
import XCTest

/// Finding 10: every user on the Mac got one shared port, so a second user's hooks reached the first user's Halo.
final class Review10Tests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "halo-review10-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func config(_ name: String) -> URL {
        folder.appending(path: "\(name)/config.json")
    }

    /// A listening socket on 127.0.0.1, as a running Halo holds its port. -1 when the port is taken.
    static func listen(on port: UInt16) -> Int32 {
        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, Darwin.listen(descriptor, 1) == 0 else {
            close(descriptor)
            return -1
        }
        return descriptor
    }

    /// A release run listens on 4256 and a dev run on 4257. The first user of a Mac gets 4256 when it is free.
    func test_defaultPortsAre4256And4257() throws {
        XCTAssertEqual(HookConfig.port, 4256)
        XCTAssertEqual(HookConfig.devPort, 4257)
        XCTAssertEqual(HookConfig.load(from: config("dev"), dev: true, user: 501).config.port, 4257)

        let held = Self.listen(on: HookConfig.port)
        if held >= 0 { close(held) }
        let first = HookConfig.load(from: config("first"), user: 501).config.port
        XCTAssertEqual(first == HookConfig.port, held >= 0, "the first user gets 4256 exactly when it is free, got \(first)")
    }

    /// First run: a free port of this user's own, never the dev port, kept at every later run.
    func test_review10_firstRunPicksAFreePortPerUserAndKeepsIt() throws {
        let first = HookConfig.load(from: config("first"), user: 501).config
        XCTAssertNotEqual(first.port, HookConfig.devPort)
        XCTAssertEqual(HookConfig.load(from: config("first"), user: 501).config, first)
        let running = Self.listen(on: first.port)
        XCTAssertGreaterThanOrEqual(running, 0, "the picked port \(first.port) was not free")
        defer { close(running) }

        let second = HookConfig.load(from: config("second"), user: 502).config
        XCTAssertNotEqual(second.port, first.port)
        let sameUser = HookConfig.load(from: config("again"), user: 501).config
        XCTAssertNotEqual(sameUser.port, first.port, "a taken port was picked")
        XCTAssertFalse([HookConfig.port, HookConfig.devPort].contains(second.port), "the second user got \(second.port)")
    }

    /// A config.json that names a port wins over the default, at every run and for every user.
    func test_review10_savedPortStays() throws {
        let file = config("saved")
        try HookConfig(port: 5123, token: "abc").save(to: file)
        XCTAssertEqual(HookConfig.load(from: file, user: 502).config.port, 5123)
        XCTAssertEqual(HookConfig.load(from: file, user: 502).config.token, "abc")
    }

    /// A port of an older build was Halo's own pick, not the person's: 47600, 47601 or one of 47602 to 47999.
    /// The config moves to a port of this build, keeps its token, and says so in the file.
    func test_configOnAFormerPortMovesToAPortOfThisBuild() throws {
        for former: UInt16 in [47600, 47601, 47705] {
            let file = config("former-\(former)")
            try HookConfig(port: former, token: "abc").save(to: file)

            let loaded = HookConfig.load(from: file, user: 501).config

            XCTAssertFalse(HookConfig.formerPorts.contains(loaded.port), "\(former) became \(loaded.port)")
            XCTAssertNotEqual(loaded.port, HookConfig.devPort)
            XCTAssertEqual(loaded.token, "abc")
            let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            XCTAssertEqual(saved["port"] as? Int, Int(loaded.port))
            XCTAssertEqual(HookConfig.load(from: file, dev: true, user: 501).config.port, HookConfig.devPort)
        }
    }

    /// A config.json that does not parse keeps every byte, with the saved status line command and notification keys.
    /// Halo runs on values in memory, says why, and a New token or a new port is refused with the same reason.
    func test_brokenConfigIsNeverOverwritten() throws {
        let file = config("broken")
        let whole = #"{"port": 47811, "token": "abc", "statusLine": {"command": "~/bin/line.sh"}, "notifications": {"preferredNotifChannel": "iterm2"},}"#
        let cases = [
            (whole, "comma before a closing bracket"), (String(whole.prefix(60)), "ends early"),
            ("{\n  // mine\n  \"port\": 47811\n}", "has a comment"), ("[47811]", "does not hold one JSON object"),
        ]
        for (text, reason) in cases {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)

            let loaded = HookConfig.load(from: file, user: 501)
            let dev = HookConfig.load(from: file, dev: true, user: 501)
            var renewed = loaded.config
            renewed.renew()
            XCTAssertThrowsError(try renewed.save(to: file)) { error in
                XCTAssertTrue(error.localizedDescription.contains(reason), error.localizedDescription)
            }

            XCTAssertEqual(String(decoding: try Data(contentsOf: file), as: UTF8.self), text, "config.json kept every byte")
            XCTAssertTrue(loaded.problem?.contains(reason) == true, loaded.problem ?? "no reason")
            XCTAssertTrue(loaded.problem?.contains("config.json") == true, loaded.problem ?? "no reason")
            XCTAssertTrue((4256...4320).contains(loaded.config.port), "runs on a port of its own: \(loaded.config.port)")
            XCTAssertNotEqual(loaded.config.port, HookConfig.devPort)
            XCTAssertEqual(loaded.config.token.count, 64, "runs on a fresh token in memory")
            XCTAssertEqual(dev.config.port, HookConfig.devPort)
            XCTAssertNotNil(dev.problem)
        }
    }

    /// A config.json that parses keeps every key the app does not own when the app adds its port and token.
    func test_configWithoutAPortKeepsTheSavedCommandWhenTheAppAddsOne() throws {
        let file = config("statusline-only")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"statusLine": {"command": "~/bin/line.sh"}}"#.utf8).write(to: file)

        let loaded = HookConfig.load(from: file, user: 501)

        XCTAssertNil(loaded.problem)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual((saved["statusLine"] as? [String: Any])?["command"] as? String, "~/bin/line.sh")
        XCTAssertEqual(saved["port"] as? Int, Int(loaded.config.port))
        XCTAssertEqual(saved["token"] as? String, loaded.config.token)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(HookConfig.load(from: file, user: 502), loaded, "the next run reads the same values")
    }

    /// The dev run keeps its fixed port.
    func test_review10_devPortStaysFixed() throws {
        XCTAssertEqual(HookConfig.load(from: config("dev"), dev: true, user: 501).config.port, HookConfig.devPort)
        let file = config("was-normal")
        _ = HookConfig.load(from: file, user: 501)
        XCTAssertEqual(HookConfig.load(from: file, dev: true, user: 501).config.port, HookConfig.devPort)
    }
}
