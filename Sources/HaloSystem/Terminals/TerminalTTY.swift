import Darwin
import Foundation

/// The controlling terminal of a process, through libproc.
enum TerminalTTY {
    /// Such as /dev/ttys003. Nil for a process with no terminal, such as a background session.
    static func of(pid: Int32) -> String? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        guard info.e_tdev != UInt32.max else { return nil }   // NODEV
        var name = [CChar](repeating: 0, count: 64)
        guard devname_r(dev_t(bitPattern: info.e_tdev), S_IFCHR, &name, Int32(name.count)) != nil else { return nil }
        let device = String(decoding: name.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
        return device.isEmpty || device == "??" ? nil : "/dev/" + device
    }

    /// "ttys003" and "/dev/ttys003" name the same terminal. AppleScript shows the long form.
    static func path(_ tty: String) -> String {
        tty.hasPrefix("/dev/") ? tty : "/dev/" + tty
    }
}
