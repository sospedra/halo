import Darwin
import Foundation
import HaloKit

/// Reads the process table through libproc. No lsof, no ps.
enum ProcessTable {
    /// Every PID on the machine.
    static func allPIDs() -> Set<Int32> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        return Set(pids.prefix(Int(filled)))
    }

    /// The children of one process. The kernel passes over every process to find them.
    static func children(of pid: Int32) -> Set<Int32> {
        var pids = [Int32](repeating: 0, count: 512)
        let filled = pids.withUnsafeMutableBytes { proc_listchildpids(pid, $0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        return Set(pids.prefix(Int(filled)).filter { $0 > 0 })
    }

    /// The parent of a process. Nil when no process has the PID.
    static func parent(of pid: Int32) -> Int32? {
        shortInfo(of: pid)?.parent
    }

    /// A first sight of one process: parent, executable name, arguments and environment. No working folder.
    /// With `needsArguments`, nil for a process of this user whose arguments cannot be read yet, such as one in its spawn.
    /// macOS shows no environment for its own binaries, such as /bin/sh, and no arguments for another user's processes.
    static func sighting(of pid: Int32, buffer: inout [UInt8], needsArguments: Bool) -> ProcessSighting? {
        guard let info = shortInfo(of: pid) else { return nil }
        let args = ProcArgs.read(pid: pid, into: &buffer)
        guard args != nil || !needsArguments || info.user != getuid() else { return nil }
        let path = args?.path ?? ""
        var sighting = ProcessSighting(pid: pid, command: path.isEmpty ? info.name : lastComponent(path), change: .new)
        sighting.parent = info.parent
        sighting.arguments = args?.arguments ?? []
        sighting.environment = args?.environment ?? [:]
        return sighting
    }

    /// The process group of a process. Nil when the process is gone.
    static func group(of pid: Int32) -> Int32? {
        let group = getpgid(pid)
        return group > 1 ? group : nil
    }

    /// True while a process group has a member.
    static func groupExists(_ group: Int32) -> Bool {
        killpg(group, 0) == 0 || errno == EPERM
    }

    /// The listening TCP ports and the bound, unconnected UDP ports of a process, sorted.
    static func listeningPorts(of pid: Int32) -> [UInt16] {
        let ports = socketDescriptors(of: pid).compactMap { listeningPort(pid: pid, descriptor: $0) }
        return Array(Set(ports)).sorted()
    }

    private static func shortInfo(of pid: Int32) -> (parent: Int32, name: String, user: uid_t)? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return (Int32(bitPattern: info.pbsi_ppid), cString(info.pbsi_comm), info.pbsi_uid)
    }

    /// When the process started, by the kernel's clock. Nil when the process is gone.
    static func started(_ pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
    }

    static func folder(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = cString(info.pvi_cdir.vip_path)
        return path.isEmpty ? nil : path
    }

    private static func socketDescriptors(of pid: Int32) -> [Int32] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let filled = descriptors.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        return descriptors.prefix(Int(filled) / stride)
            .filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) }
            .map(\.proc_fd)
    }

    private static func listeningPort(pid: Int32, descriptor: Int32) -> UInt16? {
        var info = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        guard proc_pidfdinfo(pid, descriptor, PROC_PIDFDSOCKETINFO, &info, size) == size else { return nil }
        return listeningPort(info.psi)
    }

    private static func listeningPort(_ socket: socket_info) -> UInt16? {
        switch socket.soi_kind {
        case Int32(SOCKINFO_TCP):
            let tcp = socket.soi_proto.pri_tcp
            return tcp.tcpsi_state == TSI_S_LISTEN ? port(tcp.tcpsi_ini.insi_lport) : nil
        case Int32(SOCKINFO_IN):
            let inet = socket.soi_proto.pri_in
            return socket.soi_protocol == IPPROTO_UDP && inet.insi_fport == 0 ? port(inet.insi_lport) : nil
        default:
            return nil
        }
    }

    /// libproc keeps the port in network byte order.
    private static func port(_ raw: Int32) -> UInt16? {
        let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: raw))
        return port == 0 ? nil : port
    }

    private static func lastComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    static func cString<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
