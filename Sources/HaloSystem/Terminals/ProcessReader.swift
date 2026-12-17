import Darwin
import Foundation

/// What the terminal bridges read about a process. A test injects its own.
public protocol ProcessReader: Sendable {
    /// The controlling terminal, such as /dev/ttys003. Nil for a process with none.
    func tty(of pid: Int32) -> String?
    func parent(of pid: Int32) -> Int32?
    /// The environment the process started with. Empty when macOS does not show it.
    func environment(of pid: Int32) -> [String: String]
}

/// The real reader: libproc and sysctl KERN_PROCARGS2, which macOS allows for the person's own processes.
public struct DarwinProcessReader: ProcessReader {
    public init() {}

    public func tty(of pid: Int32) -> String? {
        TerminalTTY.of(pid: pid)
    }

    public func parent(of pid: Int32) -> Int32? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(bitPattern: info.pbsi_ppid)
    }

    public func environment(of pid: Int32) -> [String: String] {
        var buffer = [UInt8](repeating: 0, count: ProcArgs.bufferSize())
        return ProcArgs.read(pid: pid, into: &buffer)?.environment ?? [:]
    }
}
