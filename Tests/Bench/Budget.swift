import Foundation

/// One row of § Requirements › Performance budgets. A value passes when it is at or under the limit.
/// A budget that no machine without a person can measure carries the reason instead of a probe.
struct Budget {
    let key: String
    let title: String
    let limit: Double
    let unit: String
    var unmeasurable: String?

    /// Timing and CPU budgets hold for the Mac of § Requirements, a 2021 or later MacBook Pro. A shared CI runner
    /// is a slower virtual machine with other jobs on its host, so `Bench --ci` reports them and the run on a
    /// quiet Mac enforces them. Sizes, memory, disk and frame counts hold on any machine, so CI enforces those.
    var timed: Bool { Self.timedKeys.contains(key) }

    static let timedKeys: Set<String> = [
        "event-to-pixel", "hook-answer", "permission-notice", "core-cpu-idle", "core-cpu-working",
        "frames-1000", "frames-5000", "still-cpu", "cold-launch", "catch-up", "seek-24h", "seek-older", "chat-open",
        "zoom-frames", "reduce-cost", "busy-day-core", "busy-day", "hidden-cpu",
    ]

    static let all = [
        Budget(key: "event-to-pixel", title: "Provider event to pixel, p95", limit: 50, unit: "ms"),
        Budget(key: "hook-answer", title: "Hook HTTP response, p99", limit: 1, unit: "ms"),
        Budget(key: "permission-notice", title: "Permission request to notification, p95", limit: 200, unit: "ms"),
        Budget(key: "core-cpu-idle", title: "Core CPU, all sessions idle", limit: 0.2, unit: "%"),
        Budget(key: "core-cpu-working", title: "Core CPU, 10 sessions working", limit: 2, unit: "%"),
        Budget(key: "core-memory", title: "Core memory", limit: 60, unit: "MB"),
        Budget(key: "app-memory", title: "App memory with the window open", limit: 100, unit: "MB"),
        Budget(key: "frames-1000", title: "Frame at 1,000 nodes, p95 (120 fps)", limit: 1_000 / 120, unit: "ms"),
        Budget(key: "frames-5000", title: "Frame at 5,000 nodes, p95 (60 fps)", limit: 1_000 / 60, unit: "ms"),
        Budget(
            key: "frame-rate-display", title: "Frame rate on a ProMotion display", limit: 0, unit: "",
            unmeasurable: "a headless run has no display link; the frame rows above time each frame's GPU work"
        ),
        Budget(key: "still-frames", title: "Frames while the graph is still", limit: 0, unit: "frames"),
        Budget(key: "still-cpu", title: "CPU while the graph is still", limit: 0.2, unit: "%"),
        Budget(key: "bundle-size", title: "App bundle size", limit: 15, unit: "MB"),
        Budget(key: "cold-launch", title: "Cold launch to first frame", limit: 400, unit: "ms"),
        Budget(key: "catch-up", title: "Catch-up after a restart", limit: 500, unit: "ms"),
        Budget(key: "seek-24h", title: "History seek in the last 24 hours", limit: 100, unit: "ms"),
        Budget(key: "seek-older", title: "History seek before the last 24 hours", limit: 300, unit: "ms"),
        Budget(key: "disk-30-days", title: "Disk for 30 days of events", limit: 200, unit: "MB"),
        Budget(key: "reduce-cost", title: "One reduce at 1,000 nodes, p99", limit: 0.5, unit: "ms"),
        Budget(key: "busy-day-core", title: "Core CPU on a busy day", limit: 2, unit: "%"),
        Budget(key: "busy-day", title: "App CPU on a busy day, window visible", limit: 5, unit: "%"),
        Budget(key: "hidden-cpu", title: "App CPU on a busy day, window hidden", limit: 1, unit: "%"),
        Budget(key: "hidden-frames", title: "Frames while the window is hidden", limit: 0, unit: "frames"),
        Budget(key: "patch-apply", title: "One patch applied, 300 nodes, p99", limit: 2, unit: "ms"),
        Budget(key: "zoom-frames", title: "Frame while zooming, 200 nodes, p99", limit: 1_000 / 120, unit: "ms"),
        Budget(key: "chat-open", title: "Chat tab click to the first rows", limit: 100, unit: "ms"),
    ]
}

/// The lines Bench prints. The last line is BENCH_OK only when every measured budget holds.
/// With `ci`, a timed budget over its limit prints WARN and does not fail the run.
enum Report {
    static func say(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    /// Prints one line per budget. Returns true when every measured budget holds and no probe failed.
    static func table(_ budgets: [Budget], measured: [String: Measurement], problems: [String: String], ci: Bool = false) -> Bool {
        var passed = true
        for budget in budgets {
            let (line, holds) = row(budget, measured[budget.key], problems[budget.key], ci: ci)
            say(line)
            // A GitHub Actions annotation, so the run's summary shows each budget the runner missed.
            if ci, line.hasPrefix("WARN"), let value = measured[budget.key] {
                say("::warning title=Bench::\(budget.title): \(number(value.value)) \(budget.unit), limit \(number(budget.limit)) \(budget.unit)")
            }
            passed = passed && holds
        }
        return passed
    }

    private static func row(_ budget: Budget, _ value: Measurement?, _ problem: String?, ci: Bool) -> (String, Bool) {
        let title = budget.title.padding(toLength: 42, withPad: " ", startingAt: 0)
        if let reason = budget.unmeasurable { return ("SKIP  \(title) not measured here: \(reason)", true) }
        guard let value else { return ("FAIL  \(title) not measured: \(problem ?? "no probe reported it")", false) }
        let holds = value.value <= budget.limit
        let warns = !holds && ci && budget.timed
        let figures = "\(number(value.value)) \(budget.unit)".padding(toLength: 14, withPad: " ", startingAt: 0)
        let limit = "limit \(number(budget.limit)) \(budget.unit)".padding(toLength: 20, withPad: " ", startingAt: 0)
        let status = holds ? "PASS" : warns ? "WARN" : "FAIL"
        return ("\(status)  \(title) \(figures) \(limit) \(value.detail)", holds || warns)
    }

    private static func number(_ value: Double) -> String {
        switch abs(value) {
        case 100...: String(format: "%.0f", value)
        case 10..<100: String(format: "%.1f", value)
        case 1..<10: String(format: "%.2f", value)
        default: String(format: "%.3f", value)
        }
    }

    static func finish(passed: Bool) {
        say(passed ? "BENCH_OK" : "BENCH_FAIL")
    }
}
