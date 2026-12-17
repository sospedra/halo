import Darwin
import Foundation
import HaloKit

/// One client of the hub socket. It answers its lines in order, one at a time.
/// A patches request streams until the client closes, so it is the last request a client sends.
final class HubConnection: @unchecked Sendable {
    private static let longestLine = 1 << 20

    private let hub: any Hub
    private let queue = DispatchQueue(label: "halo.hub-connection")
    private let channel: DispatchIO
    private let lines: AsyncStream<Data>
    private let feed: AsyncStream<Data>.Continuation
    private var pending = Data()                         // queue only
    private let lock = NSLock()
    private var worker: Task<Void, Never>?               // lock
    private var stream: Task<Void, Never>?               // lock
    private var inputEnded = false                       // lock
    private var closed = false                           // lock

    init(descriptor: Int32, hub: any Hub) {
        self.hub = hub
        channel = DispatchIO(type: .stream, fileDescriptor: descriptor, queue: queue) { _ in Darwin.close(descriptor) }
        channel.setLimit(lowWater: 1)
        (lines, feed) = AsyncStream.makeStream(of: Data.self)
    }

    func start(onClose: @escaping @Sendable () -> Void) {
        let worker = Task { [self] in
            for await line in lines { await answer(line) }
            close(now: false)
            onClose()
        }
        lock.withLock { self.worker = worker }
        channel.read(offset: 0, length: Int.max, queue: queue) { [self] done, data, _ in
            if let data, !data.isEmpty { receive(Data(data)) }
            if done { endInput() }
        }
    }

    /// Ends the connection. `now` also drops the replies still queued, else they are written first.
    func close(now: Bool = true) {
        let tasks: [Task<Void, Never>?]? = lock.withLock {
            guard !closed else { return nil }
            closed = true
            return [worker, stream]
        }
        guard let tasks else { return }
        channel.close(flags: now ? .stop : [])
        feed.finish()
        tasks.forEach { $0?.cancel() }
    }

    // MARK: - Input

    private func receive(_ data: Data) {
        pending.append(data)
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let line = pending[pending.startIndex..<end]
            pending = Data(pending[(end + 1)...])
            if !line.isEmpty { feed.yield(Data(line)) }
        }
        if pending.count > Self.longestLine { close() }
    }

    /// The client closed its side. The lines already read are still answered, but a patches stream stops.
    private func endInput() {
        feed.finish()
        let running = lock.withLock {
            inputEnded = true
            return stream
        }
        running?.cancel()
    }

    // MARK: - Requests

    private func answer(_ line: Data) async {
        guard let request = try? HaloJSON.decoder().decode(HubRequest.self, from: line) else {
            return send(.error("Send one JSON object per line, with op world, patches, health or intent."))
        }
        switch request.op {
        case .world: send(.world(await hub.world()))
        case .patches: await streamPatches()
        case .intent: await forward(request)
        case .health: send(.checks(await hub.health()))
        }
    }

    /// The halo command needs only `set`. Any other intent could act for a person, such as allowing a request.
    private func forward(_ request: HubRequest) async {
        guard let intent = request.intent else { return send(.error("An intent request needs an intent.")) }
        guard case .set = intent else { return send(.result(.refused("hub.sock takes only set intents."))) }
        let result = await hub.send(intent, from: request.from ?? HubSocket.surface)
        send(.result(result))
    }

    private func streamPatches() async {
        let task = Task { [self] in
            for await patch in hub.patches() { send(.patch(patch)) }
        }
        let ended = lock.withLock {
            stream = task
            return inputEnded || closed
        }
        if ended { task.cancel() }
        await task.value
    }

    // MARK: - Output

    private func send(_ reply: HubReply) {
        guard var line = try? HaloJSON.encoder().encode(reply) else { return }
        line.append(UInt8(ascii: "\n"))
        let data = line.withUnsafeBytes { DispatchData(bytes: $0) }
        channel.write(offset: 0, data: data, queue: queue) { [self] done, _, error in
            if done, error != 0 { close() }
        }
    }
}
