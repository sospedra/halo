// The performance budgets of § Requirements, measured on a release build of this checkout.
//
// 1. Builds HaloApp with the probes (`-DHALO_BENCH`, in .build/bench) and the bundled app (`scripts/bundle-app --release`).
// 2. Runs each probe in its own process and reads its JSON lines.
// 3. Launches the bundled app in replay mode for the cold launch and the memory of the open window.
// 4. Prints one line per budget with its value and its limit, then BENCH_OK when every measured budget holds.
//
// `Bench --ci` is for a shared CI runner: a timing or CPU budget over its limit prints WARN instead of FAIL.
// `Bench --only <key,key>` measures the named budgets alone, and builds the bundle only when one of them needs it.
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
let ci = arguments.contains("--ci")
let checkout = Checkout()
var measured: [String: Measurement] = [:]
var problems: [String: String] = [:]

let plan: Plan
do {
    plan = try Plan(arguments: arguments)
} catch {
    Report.say("Bench: \(error)")
    Report.finish(passed: false)
    exit(2)
}

Report.say("Bench: building the probes\(plan.needsBundle ? " and the release bundle" : ""). Logs: .build/bench-*.log")
do {
    let probes = plan.probes.isEmpty ? nil : try await checkout.buildProbes()
    let app = plan.needsBundle ? try await checkout.bundleApp() : nil
    if let app { measured.merge(try checkout.bundleSize(app)) { _, new in new } }
    for probe in plan.probes {
        guard let probes else { break }
        Report.say("Bench: \(probe.name)")
        switch await probe.run(probes, checkout) {
        case .success(let values): measured.merge(values) { _, new in new }
        case .failure(let failure): for key in probe.keys { problems[key] = failure.description }
        }
    }
    if let app, plan.launches {
        Report.say("Bench: launching the bundled app")
        switch await AppLaunch.measure(app, checkout) {
        case .success(let values): measured.merge(values) { _, new in new }
        case .failure(let failure): for key in AppLaunch.keys { problems[key] = failure.description }
        }
    }
} catch {
    Report.say("Bench: \(error)")
    Report.finish(passed: false)
    exit(1)
}
checkout.clean()
if ci { Report.say("Bench: CI runner, so timing and CPU budgets warn. The quiet-Mac run enforces them.") }
let passed = Report.table(plan.budgets, measured: measured, problems: problems, ci: ci)
Report.finish(passed: passed)
exit(passed ? 0 : 1)
