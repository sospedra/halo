// The performance budgets of § Requirements, measured on a release build of this checkout.
//
// 1. Builds HaloApp with the probes (`-DHALO_BENCH`, in .build/bench) and the bundled app (`scripts/bundle-app --release`).
// 2. Runs each probe in its own process and reads its JSON lines.
// 3. Launches the bundled app in replay mode for the cold launch and the memory of the open window.
// 4. Prints one line per budget with its value and its limit, then BENCH_OK when every measured budget holds.
import Foundation

let checkout = Checkout()
var measured: [String: Measurement] = [:]
var problems: [String: String] = [:]

Report.say("Bench: building the probes and the release bundle. Logs: .build/bench-*.log")
do {
    let probes = try await checkout.buildProbes()
    let app = try await checkout.bundleApp()
    measured.merge(try checkout.bundleSize(app)) { _, new in new }
    for probe in Probe.all {
        Report.say("Bench: \(probe.name)")
        switch await probe.run(probes, checkout) {
        case .success(let values): measured.merge(values) { _, new in new }
        case .failure(let failure): for key in probe.keys { problems[key] = failure.description }
        }
    }
    Report.say("Bench: launching the bundled app")
    switch await AppLaunch.measure(app, checkout) {
    case .success(let values): measured.merge(values) { _, new in new }
    case .failure(let failure): for key in AppLaunch.keys { problems[key] = failure.description }
    }
} catch {
    Report.say("Bench: \(error)")
    Report.finish(passed: false)
    exit(1)
}
checkout.clean()
let passed = Report.table(Budget.all, measured: measured, problems: problems)
Report.finish(passed: passed)
exit(passed ? 0 : 1)
