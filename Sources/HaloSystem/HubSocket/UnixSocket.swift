import Darwin
import Foundation

public enum HubSocketError: Error, Equatable {
    case pathTooLong(String)
    case inUse(String)                       // another server answers on the path
    case system(String, Int32)               // the call that failed and its errno
}

/// A listening Unix socket that only its user can open.
enum UnixSocket {
    /// Binds under a staging name, sets mode 0600, then renames it onto `path`.
    /// So the socket never shows at `path` with a wider mode.
    static func listen(at path: String) throws -> Int32 {
        let staging = path + ".new"
        unlink(staging)
        let descriptor = try check("socket", socket(AF_UNIX, SOCK_STREAM, 0))
        do {
            try bind(descriptor, to: staging)
            try check("chmod", chmod(staging, 0o600))
            guard !isServed(path) else { throw HubSocketError.inUse(path) }
            try check("rename", rename(staging, path))
            try check("listen", Darwin.listen(descriptor, 16))
            try check("fcntl", fcntl(descriptor, F_SETFL, O_NONBLOCK))
            return descriptor
        } catch {
            close(descriptor)
            unlink(staging)
            throw error
        }
    }

    /// True when a server accepts a connection on `path`.
    static func isServed(_ path: String) -> Bool {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(descriptor) }
        return (try? withAddress(path) { connect(descriptor, $0, $1) == 0 }) ?? false
    }

    private static func bind(_ descriptor: Int32, to path: String) throws {
        let status = try withAddress(path) { Darwin.bind(descriptor, $0, $1) }
        try check("bind", status)
    }

    private static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw HubSocketError.pathTooLong(path) }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes + [0]) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    @discardableResult
    private static func check(_ call: String, _ status: Int32) throws -> Int32 {
        guard status >= 0 else { throw HubSocketError.system(call, errno) }
        return status
    }
}
