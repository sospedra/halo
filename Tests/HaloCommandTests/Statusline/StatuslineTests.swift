@testable import halo
import XCTest

/// C8: `halo statusline` posts the payload to the core, runs the saved command with the same input,
/// and prints that command's output unchanged. Every test uses a temporary folder for its files.
final class StatuslineTests: XCTestCase {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let payload = root.appending(path: "Fixtures/0b/statusline.json")

    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "statusline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A saved command that keeps its input in a file and prints a fixed status line with a symbol.
    func savedCommand() -> (command: String, seen: URL, prints: Data) {
        let seen = folder.appending(path: "seen.json")
        return ("cat > '\(seen.path)'; printf 'meridian \\342\\234\\223 9%%\\n'", seen, Data("meridian \u{2713} 9%\n".utf8))
    }

    /// Runs the tap in process and returns its exit status and everything it printed.
    func tap(_ input: Data, _ config: TapConfig) throws -> (status: Int32, output: Data) {
        let pipe = Pipe()
        let status = Statusline.tap(input, config: config, output: pipe.fileHandleForWriting)
        try pipe.fileHandleForWriting.close()
        return (status, pipe.fileHandleForReading.readDataToEndOfFile())
    }

    func test_C8_statuslineTapPostsAndRunsSavedCommand() throws {
        let core = try FakeCore()
        let input = try Data(contentsOf: Self.payload)
        let saved = savedCommand()
        let config = TapConfig(address: TapAddress(port: core.port, token: "tok3n"), command: saved.command)

        let start = Date()
        let result = try tap(input, config)

        XCTAssertTrue(core.waitForRequest())
        let request = try XCTUnwrap(core.requests.first)
        XCTAssertEqual(request.line, "POST /t/tok3n HTTP/1.1")
        XCTAssertEqual(request.body, input)
        XCTAssertLessThan(request.at.timeIntervalSince(start), Statusline.postLimit)
        XCTAssertEqual(try Data(contentsOf: saved.seen), input)
        XCTAssertEqual(result.output, saved.prints)
        XCTAssertEqual(result.status, 0)
    }

    func test_C8_statuslineWithNoSavedCommandPostsAndPrintsNothing() throws {
        let core = try FakeCore()
        let input = try Data(contentsOf: Self.payload)

        let result = try tap(input, TapConfig(address: TapAddress(port: core.port, token: "t"), command: nil))

        XCTAssertTrue(core.waitForRequest())
        XCTAssertEqual(core.requests.first?.body, input)
        XCTAssertEqual(result.output, Data())
        XCTAssertEqual(result.status, 0)
    }

    func test_C8_statuslineRunsSavedCommandWhenHaloIsDown() throws {
        let saved = savedCommand()
        let silent = try FakeCore(answers: false)
        let input = try Data(contentsOf: Self.payload)

        let start = Date()
        let result = try tap(input, TapConfig(address: TapAddress(port: silent.port, token: "t"), command: saved.command))
        let elapsed = Date().timeIntervalSince(start)
        let down = try tap(input, TapConfig(address: TapAddress(port: 9, token: "t"), command: saved.command))

        XCTAssertEqual(result.output, saved.prints)
        XCTAssertEqual(down.output, saved.prints)
        XCTAssertLessThan(elapsed, 2, "a core that never answers holds the tap for 50 ms at most")
    }

    func test_C8_statuslineKeepsTheSavedCommandExitStatus() throws {
        let result = try tap(Data("{}".utf8), TapConfig(address: nil, command: "printf partial; exit 3"))

        XCTAssertEqual(result.output, Data("partial".utf8))
        XCTAssertEqual(result.status, 3)
    }

    func test_C8_statuslineCommandReadsHalosConfigFromHome() throws {
        let core = try FakeCore()
        let saved = savedCommand()
        let config: [String: Any] = ["port": Int(core.port), "token": "fr0m-config", "statusLine": ["type": "command", "command": saved.command]]
        let file = TapConfig.file(["HOME": folder.path])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: config).write(to: file)
        let input = try Data(contentsOf: Self.payload)

        let process = Process()
        let output = Pipe()
        let stdin = Pipe()
        process.executableURL = try Self.haloBinary()
        process.arguments = ["statusline"]
        process.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin"]
        process.standardInput = stdin
        process.standardOutput = output
        try process.run()
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
        let printed = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(printed, saved.prints)
        XCTAssertTrue(core.waitForRequest())
        XCTAssertEqual(core.requests.first?.line, "POST /t/fr0m-config HTTP/1.1")
        XCTAssertEqual(core.requests.first?.body, input)
    }

    /// The halo product next to the test bundle.
    static func haloBinary() throws -> URL {
        let products = Bundle(for: StatuslineTests.self).bundleURL.deletingLastPathComponent()
        let candidates = [products.appending(path: "halo"), root.appending(path: ".build/debug/halo")]
        return try XCTUnwrap(candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) })
    }
}
