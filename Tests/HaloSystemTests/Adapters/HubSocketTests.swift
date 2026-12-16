import Darwin
import Foundation
import HaloKit
import HaloSystem
import XCTest

/// A test client speaks the line protocol over a temporary hub.sock.
final class HubSocketTests: XCTestCase {
    private func busyWorld() throws -> World {
        try HaloJSON.decoder().decode(World.self, from: Data(contentsOf: fixtures.appending(path: "worlds/busy.json")))
    }

    private func serve(_ hub: StubHub) throws -> HubSocket {
        let folder = try temporaryFolder()
        let socket = HubSocket(hub: hub, path: folder.appending(path: "hub.sock").path)
        try socket.start()
        addTeardownBlock {
            socket.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        return socket
    }

    func test_hubSocketServesTheWorld() throws {
        let world = try busyWorld()
        let socket = try serve(StubHub(world: world))
        let client = try LineClient(path: socket.path)

        try client.send(#"{"op":"world"}"#)
        let reply = try client.reply()

        XCTAssertEqual(reply.world, world)
        XCTAssertNil(reply.error)
    }

    func test_hubSocketIsPrivateToItsUser() throws {
        let socket = try serve(StubHub(world: try busyWorld()))
        var info = stat()
        XCTAssertEqual(stat(socket.path, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFSOCK)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
    }

    func test_hubSocketStreamsPatchesUntilTheClientCloses() throws {
        let first = WorldPatch(at: Date(timeIntervalSince1970: 1_797_000_000))
        let second = WorldPatch(at: Date(timeIntervalSince1970: 1_797_000_001))
        let hub = StubHub(world: try busyWorld(), patches: [first, second])
        let socket = try serve(hub)
        let client = try LineClient(path: socket.path)

        try client.send(#"{"op":"patches"}"#)
        let replies = [try client.reply(), try client.reply()]
        client.close()

        XCTAssertEqual(replies.map(\.patch), [first, second])
        XCTAssertTrue(hub.waitForPatchStreamToEnd(), "the patch stream kept running after the client left")
    }

    func test_hubSocketForwardsAnIntentAndReturnsItsResult() throws {
        let hub = StubHub(world: try busyWorld())
        let socket = try serve(hub)
        let client = try LineClient(path: socket.path)
        let intent = Intent.decide(PermissionID(raw: "perm-1"), .allow(confirmed: true))
        let request = try HaloJSON.encoder().encode(HubRequest.intent(intent, from: SurfaceID(raw: "cli")))

        try client.send(String(decoding: request, as: UTF8.self))
        let reply = try client.reply()

        XCTAssertEqual(reply.result, .accepted)
        XCTAssertEqual(hub.intents.map(\.intent), [intent])
        XCTAssertEqual(hub.intents.map(\.from), [SurfaceID(raw: "cli")])
    }

    func test_hubSocketAnswersRequestsInOrder() throws {
        let hub = StubHub(world: try busyWorld())
        let socket = try serve(hub)
        let client = try LineClient(path: socket.path)
        let intent = Intent.rename(NodeID(raw: "claude-code/session/lantern"), "LANTERN")
        let request = try HaloJSON.encoder().encode(HubRequest.intent(intent, from: SurfaceID(raw: "cli")))

        try client.send(#"{"op":"world"}"# + "\n" + String(decoding: request, as: UTF8.self))
        let replies = [try client.reply(), try client.reply()]

        XCTAssertNotNil(replies[0].world)
        XCTAssertEqual(replies[1].result, .accepted)
    }

    func test_hubSocketAnswersAClientThatClosedItsSendingSide() throws {
        let world = try busyWorld()
        let socket = try serve(StubHub(world: world))
        let client = try LineClient(path: socket.path)

        try client.send(#"{"op":"world"}"#)
        client.finishSending()

        XCTAssertEqual(try client.reply().world, world)
    }

    func test_hubSocketAnswersAMalformedLineWithAnError() throws {
        let socket = try serve(StubHub(world: try busyWorld()))
        let client = try LineClient(path: socket.path)

        try client.send("world, please")
        let reply = try client.reply()

        XCTAssertNotNil(reply.error)
        XCTAssertNil(reply.world)
    }

    func test_hubSocketServesSeveralClients() throws {
        let world = try busyWorld()
        let socket = try serve(StubHub(world: world))
        let clients = try (0..<3).map { _ in try LineClient(path: socket.path) }

        try clients.forEach { try $0.send(#"{"op":"world"}"#) }

        XCTAssertEqual(try clients.map { try $0.reply().world }, [world, world, world])
    }

    func test_secondServerOnTheSamePathIsRefused() throws {
        let socket = try serve(StubHub(world: try busyWorld()))
        let second = HubSocket(hub: StubHub(world: try busyWorld()), path: socket.path)

        XCTAssertThrowsError(try second.start()) { error in
            XCTAssertEqual(error as? HubSocketError, .inUse(socket.path))
        }
        XCTAssertNoThrow(try LineClient(path: socket.path))
    }

    func test_stopRemovesTheSocket() throws {
        let socket = try serve(StubHub(world: try busyWorld()))
        socket.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: socket.path))
        XCTAssertThrowsError(try LineClient(path: socket.path))
    }
}

/// A Hub with a fixed World and fixed patches. It records intents and the end of each patch stream.
final class StubHub: Hub, @unchecked Sendable {
    struct Sent {
        var intent: Intent
        var from: SurfaceID
    }

    private let fixed: World
    private let patchList: [WorldPatch]
    private let lock = NSLock()
    private var sent: [Sent] = []
    private let ended = DispatchSemaphore(value: 0)

    init(world: World, patches: [WorldPatch] = []) {
        fixed = world
        patchList = patches
    }

    var intents: [Sent] { lock.withLock { sent } }

    func waitForPatchStreamToEnd() -> Bool {
        ended.wait(timeout: .now() + 2) == .success
    }

    func world() async -> World { fixed }

    /// The stream stays open after the fixed patches, as a live hub's does.
    func patches() -> AsyncStream<WorldPatch> {
        let (stream, continuation) = AsyncStream.makeStream(of: WorldPatch.self)
        patchList.forEach { continuation.yield($0) }
        continuation.onTermination = { [ended] _ in ended.signal() }
        return stream
    }

    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult {
        lock.withLock { sent.append(Sent(intent: intent, from: surface)) }
        return .accepted
    }

    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    func world(at moment: Date) async throws -> World { fixed }
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] { [] }
    func health() async -> [ProviderID: [Check]] { [:] }
}

/// A blocking client of the line protocol, with a 2 s read timeout.
final class LineClient {
    private var descriptor: Int32
    private var buffer = Data()

    init(path: String) throws {
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8) + [0]) }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard status == 0 else {
            Darwin.close(descriptor)
            throw POSIXError(.ECONNREFUSED)
        }
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit { close() }

    func send(_ line: String) throws {
        let bytes = Array((line + "\n").utf8)
        guard write(descriptor, bytes, bytes.count) == bytes.count else { throw POSIXError(.EPIPE) }
    }

    /// The next line, decoded.
    func reply() throws -> HubReply {
        try HaloJSON.decoder().decode(HubReply.self, from: line())
    }

    /// Half-closes the socket: the server reads the end of input, and can still write.
    func finishSending() {
        shutdown(descriptor, SHUT_WR)
    }

    func close() {
        guard descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }

    private func line() throws -> Data {
        while true {
            if let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex..<end]
                buffer = Data(buffer[(end + 1)...])
                return Data(line)
            }
            var chunk = [UInt8](repeating: 0, count: 65_536)
            let count = read(descriptor, &chunk, chunk.count)
            guard count > 0 else { throw POSIXError(.ETIMEDOUT) }
            buffer.append(contentsOf: chunk.prefix(count))
        }
    }
}
