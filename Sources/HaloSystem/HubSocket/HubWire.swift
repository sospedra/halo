import Foundation
import HaloKit

/// One line from a client: `{"op":"world"}`, `{"op":"patches"}`, `{"op":"health"}`,
/// or `{"op":"intent","intent":…,"from":"cli"}`.
/// Values use HaloJSON, so the line has the same form as the store and the fixtures.
public struct HubRequest: Codable, Sendable, Equatable {
    public enum Op: String, Codable, Sendable { case world, patches, intent, health }

    public var op: Op
    public var intent: Intent?
    public var from: SurfaceID?              // "cli" when absent

    public init(op: Op) {
        self.op = op
    }

    public static func intent(_ intent: Intent, from surface: SurfaceID) -> HubRequest {
        var request = HubRequest(op: .intent)
        request.intent = intent
        request.from = surface
        return request
    }
}

/// One line to a client. Exactly one field is set.
/// world answers world. patch is one line of the patches stream, which runs until the client closes. result answers intent.
/// checks answers health (decision 9.22).
public struct HubReply: Codable, Sendable, Equatable {
    public var world: World?
    public var patch: WorldPatch?
    public var result: IntentResult?
    public var checks: [ProviderID: [Check]]?
    public var error: String?

    private init() {}

    public static func world(_ world: World) -> HubReply {
        var reply = HubReply()
        reply.world = world
        return reply
    }

    public static func patch(_ patch: WorldPatch) -> HubReply {
        var reply = HubReply()
        reply.patch = patch
        return reply
    }

    public static func result(_ result: IntentResult) -> HubReply {
        var reply = HubReply()
        reply.result = result
        return reply
    }

    public static func checks(_ checks: [ProviderID: [Check]]) -> HubReply {
        var reply = HubReply()
        reply.checks = checks
        return reply
    }

    public static func error(_ text: String) -> HubReply {
        var reply = HubReply()
        reply.error = text
        return reply
    }
}
