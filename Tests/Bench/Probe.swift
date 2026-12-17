import Foundation

/// One probe of the release build: `HaloApp --bench <name>`. Each runs in its own process, so a footprint or a
/// CPU reading holds only that probe's work.
struct Probe {
    let name: String
    let keys: [String]
    let timeout: Duration

    static let all = [
        Probe(name: "frames-1000", keys: ["frames-1000"], timeout: .seconds(120)),
        Probe(name: "frames-5000", keys: ["frames-5000"], timeout: .seconds(300)),
        Probe(name: "event-to-pixel", keys: ["event-to-pixel"], timeout: .seconds(120)),
        Probe(name: "still", keys: ["still-frames", "still-cpu"], timeout: .seconds(120)),
        Probe(name: "hooks", keys: ["hook-answer", "permission-notice"], timeout: .seconds(120)),
        Probe(name: "core", keys: ["core-memory", "core-cpu-idle", "core-cpu-working"], timeout: .seconds(180)),
        Probe(name: "month", keys: ["disk-30-days", "seek-24h", "seek-older", "catch-up"], timeout: .seconds(900)),
        Probe(name: "reduce-cost", keys: ["reduce-cost"], timeout: .seconds(120)),
        Probe(name: "busy-day-core", keys: ["busy-day-core"], timeout: .seconds(300)),
        Probe(name: "busy-day", keys: ["busy-day"], timeout: .seconds(300)),
        Probe(name: "hidden-cpu", keys: ["hidden-cpu", "hidden-frames"], timeout: .seconds(300)),
        Probe(name: "patch-apply", keys: ["patch-apply"], timeout: .seconds(120)),
        Probe(name: "zoom-frames", keys: ["zoom-frames"], timeout: .seconds(120)),
        Probe(name: "chat-open", keys: ["chat-open"], timeout: .seconds(300)),
    ]

    func run(_ binary: URL, _ checkout: Checkout) async -> Result<[String: Measurement], Run.Failure> {
        let arguments = ["--bench", name, "--fixtures", checkout.fixtures.path, "--work", checkout.work.path]
        do {
            let output = try await Run.capture(binary, arguments, log: checkout.log("probes"), in: checkout.root, timeout: timeout)
            let lines = output.split(separator: UInt8(ascii: "\n"))
            let values = try lines.map { try JSONDecoder().decode(Measurement.self, from: Data($0)) }
            return .success(Dictionary(values.map { ($0.name, $0) }) { _, new in new })
        } catch let failure as Run.Failure {
            return .failure(failure)
        } catch {
            return .failure(Run.Failure(description: "\(name): \(error)"))
        }
    }
}
