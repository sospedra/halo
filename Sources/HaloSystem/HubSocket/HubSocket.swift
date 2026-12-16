import Darwin
import Foundation
import HaloKit

/// Serves any Hub on a Unix socket with mode 0600, for the halo command.
/// Each message is one JSON object on one line: world, patches as a stream, and intent. See HubRequest and HubReply.
public final class HubSocket: @unchecked Sendable {
    /// The surface an intent comes from when its request names none.
    public static let surface = SurfaceID(raw: "cli")

    /// hub.sock in Halo's data folder.
    public static var defaultPath: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: "Halo/hub.sock").path
    }

    public let path: String
    private let hub: any Hub
    private let queue = DispatchQueue(label: "halo.hub-socket")
    private var listener: (any DispatchSourceRead)?                  // queue
    private var connections: [ObjectIdentifier: HubConnection] = [:]  // queue

    public init(hub: any Hub, path: String = HubSocket.defaultPath) {
        self.hub = hub
        self.path = path
    }

    deinit { stop() }

    /// Creates the socket and accepts clients. Throws when another server answers on the path.
    public func start() throws {
        try queue.sync {
            guard listener == nil else { return }
            try makeFolder()
            let descriptor = try UnixSocket.listen(at: path)
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptAll(descriptor) }
            source.setCancelHandler { close(descriptor) }
            listener = source
            source.resume()
        }
    }

    /// Closes every client and removes the socket.
    public func stop() {
        let wasServing = queue.sync {
            defer { listener = nil }
            listener?.cancel()
            connections.values.forEach { $0.close() }
            connections = [:]
            return listener != nil
        }
        if wasServing { unlink(path) }
    }

    /// The data folder is private to its user. An existing folder keeps its mode.
    private func makeFolder() throws {
        let folder = (path as NSString).deletingLastPathComponent
        guard !FileManager.default.fileExists(atPath: folder) else { return }
        try FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
    }

    private func acceptAll(_ descriptor: Int32) {
        while true {
            let client = accept(descriptor, nil, nil)
            guard client >= 0 else { return }
            open(client)
        }
    }

    private func open(_ client: Int32) {
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let connection = HubConnection(descriptor: client, hub: hub)
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        connection.start { [weak self] in
            guard let self else { return }
            queue.async { [weak self] in self?.connections[key] = nil }
        }
    }
}
