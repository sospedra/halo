import Darwin
import Foundation
import HaloClaudeCode
import XCTest

/// Finding 10: every user on the Mac got port 47600, so a second user's hooks reached the first user's Halo.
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

    /// First run: a free port of this user's own, never the shared 47600 or the dev port, kept at every later run.
    func test_review10_firstRunPicksAFreePortPerUserAndKeepsIt() throws {
        let first = try HookConfig.load(from: config("first"), user: 501)
        XCTAssertFalse([HookConfig.port, HookConfig.devPort].contains(first.port), "port \(first.port)")
        XCTAssertEqual(try HookConfig.load(from: config("first"), user: 501), first)
        let running = Self.listen(on: first.port)
        XCTAssertGreaterThanOrEqual(running, 0, "the picked port \(first.port) was not free")
        defer { close(running) }

        let second = try HookConfig.load(from: config("second"), user: 502)
        XCTAssertNotEqual(second.port, first.port)
        let sameUser = try HookConfig.load(from: config("again"), user: 501)
        XCTAssertNotEqual(sameUser.port, first.port, "a taken port was picked")
        XCTAssertFalse([HookConfig.port, HookConfig.devPort].contains(second.port))
    }

    /// A saved port stays, also the old shared one, so existing hook entries keep working.
    func test_review10_savedPortStays() throws {
        let file = config("saved")
        try HookConfig(port: HookConfig.port, token: "abc").save(to: file)
        XCTAssertEqual(try HookConfig.load(from: file, user: 502).port, HookConfig.port)
        XCTAssertEqual(try HookConfig.load(from: file, user: 502).token, "abc")
    }

    /// The dev run keeps its fixed port 47601.
    func test_review10_devPortStaysFixed() throws {
        XCTAssertEqual(try HookConfig.load(from: config("dev"), dev: true, user: 501).port, HookConfig.devPort)
        let file = config("was-normal")
        _ = try HookConfig.load(from: file, user: 501)
        XCTAssertEqual(try HookConfig.load(from: file, dev: true, user: 501).port, HookConfig.devPort)
    }
}
