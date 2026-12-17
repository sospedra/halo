#if HALO_BENCH
import Darwin
import Foundation

/// What the probes read off the clock and the process.
enum Measure {
    enum Failure: Error, CustomStringConvertible {
        case timedOut(String)

        var description: String {
            switch self {
            case .timedOut(let what): "timed out waiting for \(what)"
            }
        }
    }

    static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
    }

    /// The value at the fraction of the sorted samples, such as 0.95 for p95.
    static func percentile(_ samples: [Double], _ fraction: Double) -> Double {
        let sorted = samples.sorted()
        guard !sorted.isEmpty else { return .nan }
        return sorted[Int((Double(sorted.count - 1) * fraction).rounded(.up))]
    }

    static func summary(_ samples: [Double], unit: String = "ms") -> String {
        let p50 = percentile(samples, 0.5)
        let maximum = samples.max() ?? .nan
        return String(format: "n %d, p50 %.3f %@, max %.3f %@", samples.count, p50, unit, maximum, unit)
    }

    /// The user and system time of this process, in seconds.
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// The user and system time of the calling thread, in seconds.
    static func threadSeconds() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard status == KERN_SUCCESS else { return .nan }
        return Double(info.user_time.seconds + info.system_time.seconds) + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
    }

    private static func seconds(_ time: timeval) -> Double {
        Double(time.tv_sec) + Double(time.tv_usec) / 1e6
    }

    /// The memory the system charges this process: its physical footprint, as Activity Monitor shows it.
    static func footprintMB() -> Double {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return .nan }
        return Double(info.ri_phys_footprint) / 1_048_576
    }

    /// Waits until the condition holds, checking every 5 ms. Throws after the limit.
    @MainActor static func wait(for what: String, limit: Duration = .seconds(60), _ done: @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now + limit
        while await !done() {
            guard ContinuousClock.now < deadline else { throw Failure.timedOut(what) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
#endif
