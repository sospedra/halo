import CoreGraphics
import Darwin
import Foundation

/// The bundled release app in replay mode, as `scripts/run-dev --replay` runs it: the time from the launch to its
/// window on screen, and the memory of the open window once the busy day has loaded.
enum AppLaunch {
    static let keys = ["cold-launch", "app-memory"]
    static let launches = 5
    /// The window shows the busy day within this time of its first frame, and the memory reads after it.
    static let settle: Duration = .seconds(4)

    struct Launch {
        let firstFrame: Double
        let footprint: Double
    }

    static func measure(_ app: URL, _ checkout: Checkout) async -> Result<[String: Measurement], Run.Failure> {
        var runs: [Launch] = []
        for _ in 0..<launches {
            switch await launch(app, checkout) {
            case .success(let run): runs.append(run)
            case .failure(let failure): return .failure(failure)
            }
        }
        let firsts = runs.map(\.firstFrame).sorted()
        let median = firsts[firsts.count / 2]
        let memory = runs.map(\.footprint).max() ?? .nan
        let each = firsts.map { String(format: "%.0f", $0) }.joined(separator: ", ")
        return .success([
            "cold-launch": Measurement(name: "cold-launch", value: median, detail: "median of \(launches) launches to the window on screen: \(each) ms, warm file cache"),
            "app-memory": Measurement(name: "app-memory", value: memory, detail: "largest physical footprint, busy day loaded, window open"),
        ])
    }

    private static func launch(_ app: URL, _ checkout: Checkout) async -> Result<Launch, Run.Failure> {
        let process = Process()
        process.executableURL = app.appending(path: "Contents/MacOS/Halo")
        process.arguments = ["--replay", checkout.fixtures.appending(path: "logs/busy-day.jsonl").path, "--replay-instant", "--quit-after", "8"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let start = ContinuousClock.now
        do {
            try process.run()
        } catch {
            return .failure(Run.Failure(description: "the bundled app did not start: \(error)"))
        }
        defer { stop(process) }
        guard let shown = await firstWindow(of: process.processIdentifier, after: start) else {
            return .failure(Run.Failure(description: "no window in 10 s: the app needs a logged-in window server session"))
        }
        try? await Task.sleep(for: settle)
        return .success(Launch(firstFrame: shown, footprint: footprintMB(of: process.processIdentifier)))
    }

    /// Milliseconds from the launch to the first normal window of the process on screen, polled every 2 ms.
    private static func firstWindow(of pid: pid_t, after start: ContinuousClock.Instant) async -> Double? {
        while ContinuousClock.now - start < .seconds(10) {
            if hasWindow(pid) { return milliseconds(ContinuousClock.now - start) }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return nil
    }

    private static func hasWindow(_ pid: pid_t) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            let owner = window[kCGWindowOwnerPID as String] as? pid_t
            let layer = window[kCGWindowLayer as String] as? Int
            let bounds = window[kCGWindowBounds as String] as? [String: Double]
            return owner == pid && layer == 0 && (bounds?["Width"] ?? 0) >= 900
        }
    }

    private static func footprintMB(of pid: pid_t) -> Double {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : .nan
    }

    /// SIGTERM quits the app the way chart 10 drains. A run that hangs gets SIGKILL after 5 s.
    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning, Date() < deadline { usleep(20_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
    }
}
