import Darwin
import Foundation

/// Watches processes through kqueue EVFILT_PROC: exit with its status, fork and exec.
final class ProcessWatch: Sendable {
    enum Change: Equatable, Sendable {
        case exited(Int32, status: Int32)
        case forked(Int32)
        case execed(Int32)
    }

    let descriptor: Int32 = kqueue()
    private static let forks = UInt32(bitPattern: NOTE_FORK)
    private static let life = NOTE_EXIT | UInt32(bitPattern: NOTE_EXITSTATUS | NOTE_EXEC)

    deinit { close(descriptor) }

    /// Starts to watch the forks of one process. False when the process is already gone.
    /// A command that a hook or a status line runs forks, execs and exits within a moment, and each change
    /// the watch reports wakes the tracker. So the tracker asks for the forks only, until it shows the process.
    func add(_ pid: Int32) -> Bool {
        register(pid, Self.forks)
    }

    /// Watches the exit, with its status, and the execs of the process too. False when the process is gone.
    func follow(_ pid: Int32) -> Bool {
        register(pid, Self.forks | Self.life)
    }

    private func register(_ pid: Int32, _ notes: UInt32) -> Bool {
        var change = kevent(
            ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_RECEIPT),
            fflags: notes, data: 0, udata: nil
        )
        var receipt = kevent()
        guard kevent(descriptor, &change, 1, &receipt, 1, nil) == 1 else { return false }
        return receipt.data == 0
    }

    /// Every change queued since the last call. It never blocks.
    func drain() -> [Change] {
        var events = Array(repeating: kevent(), count: 64)
        var zero = timespec()
        var changes: [Change] = []
        while true {
            let count = Int(kevent(descriptor, nil, 0, &events, Int32(events.count), &zero))
            guard count > 0 else { break }
            changes += events.prefix(count).flatMap(Self.changes)
            if count < events.count { break }
        }
        return changes
    }

    private static func changes(_ event: kevent) -> [Change] {
        let pid = Int32(truncatingIfNeeded: event.ident)
        var changes: [Change] = []
        if event.fflags & UInt32(bitPattern: NOTE_FORK) != 0 { changes.append(.forked(pid)) }
        if event.fflags & UInt32(bitPattern: NOTE_EXEC) != 0 { changes.append(.execed(pid)) }
        if event.fflags & NOTE_EXIT != 0 {
            changes.append(.exited(pid, status: exitCode(wait: Int32(truncatingIfNeeded: event.data))))
        }
        return changes
    }

    /// The shell form of a wait status: the exit code, or 128 plus the signal that ended the process.
    static func exitCode(wait: Int32) -> Int32 {
        let signal = wait & 0x7f
        return signal == 0 ? (wait >> 8) & 0xff : 128 + signal
    }
}
