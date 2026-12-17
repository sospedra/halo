import FlyingFox
import Foundation
import HaloKit

/// Answers hooks on 127.0.0.1 (C1). Every request needs the token in its path, or it gets 404.
/// A hook gets 204 before its body is parsed. A PermissionRequest is held until a step answers it.
struct HookRouter: HTTPHandler {
    let token: String
    let inbox: AsyncStream<Input>.Continuation
    let now: @Sendable () -> Date

    static let nameKey = Array("\"hook_event_name\"".utf8)
    static let permissionName = Array("\"PermissionRequest\"".utf8)
    static let separators: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D, 0x3A]

    func handleRequest(_ request: HTTPRequest) async throws -> HTTPResponse {
        let at = now()
        let parts = request.path.split(separator: "/")
        guard parts.count == 2, TokenCheck.matches(parts[1], token) else { return HTTPResponse(statusCode: .notFound) }
        switch (request.method, parts[0]) {
        case (.POST, "h"):
            return await hook(try await request.bodyData, at: at)
        case (.POST, "s"):
            let body = try await request.bodyData
            inbox.yield(.hook(Delivery(raw: body, at: at, route: .command(Self.launch(request)), hold: nil)))
            return HTTPResponse(statusCode: .noContent)
        case (.POST, "t"):
            inbox.yield(.status(try await request.bodyData, at: at))
            return HTTPResponse(statusCode: .noContent)
        case (.GET, "h"):
            return HTTPResponse(statusCode: .ok, body: Data("ok".utf8))
        default:
            return HTTPResponse(statusCode: .notFound)
        }
    }

    private func hook(_ body: Data, at: Date) async -> HTTPResponse {
        guard Self.isPermissionRequest(body) else {
            inbox.yield(.hook(Delivery(raw: body, at: at, route: .http, hold: nil)))
            return HTTPResponse(statusCode: .noContent)
        }
        let hold = Hold()
        inbox.yield(.hook(Delivery(raw: body, at: at, route: .http, hold: hold)))
        return Self.response(await hold.wait())
    }

    /// Finds the hook name without parsing the body. A quote inside a JSON string is escaped,
    /// so the key with its own quotes appears only as a real key.
    static func isPermissionRequest(_ body: Data) -> Bool {
        guard let key = body.firstRange(of: nameKey) else { return false }
        return body[key.upperBound...].drop { separators.contains($0) }.starts(with: permissionName)
    }

    static func launch(_ request: HTTPRequest) -> Launch {
        let value = { (name: String) -> String? in
            guard let text = request.query.first(where: { $0.name == name })?.value, !text.isEmpty else { return nil }
            return text
        }
        return Launch(pid: value("pid").flatMap(PID.parse), socket: value("sock"), token: value("tok"))
    }

    static func response(_ reply: HeldReply) -> HTTPResponse {
        switch reply {
        case .pass:
            HTTPResponse(statusCode: .noContent)
        case .decision(let body):
            HTTPResponse(statusCode: .ok, headers: [.contentType: "application/json"], body: body)
        }
    }
}

/// § Security: the token in a request path. Every byte is compared, so the time a check takes
/// does not tell how much of a guess was right.
public enum TokenCheck {
    public static func matches(_ given: some StringProtocol, _ token: String) -> Bool {
        let guess = Array(given.utf8)
        let secret = Array(token.utf8)
        guard guess.count == secret.count else { return false }
        var difference: UInt8 = 0
        for index in secret.indices { difference |= guess[index] ^ secret[index] }
        return difference == 0
    }
}

/// The FlyingFox server, bound to 127.0.0.1 only.
final class HookServer: Sendable {
    private let server: HTTPServer
    private let running = Locked<Task<Void, Never>?>(nil)

    init(port: UInt16, router: HookRouter, holdLimit: Duration) throws {
        let address = try sockaddr_in.inet(ip4: "127.0.0.1", port: port)
        // A handler past this deadline gets cancelled, so it must outlast the longest hold.
        let timeout = Double(holdLimit.components.seconds) + 60
        server = HTTPServer(address: address, timeout: timeout, logger: .disabled, handler: router)
    }

    /// Starts listening. Returns the bound port, or nil when the port is taken.
    func start() async -> UInt16? {
        let server = server
        running.write { $0 = Task { try? await server.run() } }
        guard (try? await server.waitUntilListening(timeout: 5)) != nil else { return nil }
        guard case .ip4(_, let port)? = await server.listeningAddress else { return nil }
        return port
    }

    func stop() async {
        await server.stop(timeout: 1)
        running.write { $0?.cancel() }
    }
}
