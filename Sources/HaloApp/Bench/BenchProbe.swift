#if HALO_BENCH
import AppKit
import Foundation
import HaloUI
import SwiftUI

/// One measurement that `swift run -c release Bench` asks of a release build: `HaloApp --bench <probe>
/// --fixtures <folder> --work <folder>`. The probe prints one JSON line per value it measured, then exits.
/// Only a build with `-DHALO_BENCH` holds the probes. The bundled app never does.
@MainActor enum BenchProbe {
    struct Context: Sendable {
        let fixtures: URL
        let work: URL
    }

    struct Result: Encodable {
        let name: String
        let value: Double
        let detail: String
    }

    typealias Probe = @MainActor (Context) async throws -> [Result]

    static let probes: [String: Probe] = [
        "frames-1000": { try await GraphProbes.frames($0, sessions: 50) },
        "frames-5000": { try await GraphProbes.frames($0, sessions: 250) },
        "event-to-pixel": GraphProbes.eventToPixel,
        "still": GraphProbes.still,
        "hooks": HookProbes.run,
        "core": CoreProbes.memoryAndIdle,
        "month": MonthProbes.run,
        "reduce-cost": ReduceProbe.run,
        "busy-day-core": BusyDayProbes.core,
        "busy-day": BusyDayProbes.visible,
        "hidden-cpu": BusyDayProbes.hidden,
        "churn": ChurnHelper.run,
        "patch-apply": SceneProbes.patchApply,
        "zoom-frames": SceneProbes.zoomFrames,
        "layout-churn": SceneProbes.layoutChurn,
        "chat-open": ChatProbes.open,
    ]

    /// Runs the probe the arguments name and exits. Returns at once when they name none.
    static func runIfAsked(_ arguments: [String] = CommandLine.arguments) {
        guard let name = value(of: "--bench", in: arguments) else { return }
        let context = Context(
            fixtures: URL(filePath: value(of: "--fixtures", in: arguments) ?? "Fixtures"),
            work: URL(filePath: value(of: "--work", in: arguments) ?? NSTemporaryDirectory()).appending(path: name)
        )
        Task { exit(await run(name, context)) }
        RunLoop.main.run()
    }

    private static func run(_ name: String, _ context: Context) async -> Int32 {
        guard let probe = probes[name] else {
            report(error: "no probe named \(name)")
            return 2
        }
        do {
            try? FileManager.default.removeItem(at: context.work)
            try FileManager.default.createDirectory(at: context.work, withIntermediateDirectories: true)
            for result in try await probe(context) { print(result) }
            return 0
        } catch {
            report(error: "\(name): \(error)")
            return 1
        }
    }

    private static func value(of flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    private static func print(_ result: Result) {
        guard let line = try? JSONEncoder().encode(result) else { return }
        FileHandle.standardOutput.write(line + Data("\n".utf8))
    }

    private static func report(error: String) {
        FileHandle.standardError.write(Data("bench probe failed: \(error)\n".utf8))
    }
}

/// What the window hosts under its chrome in a memory run of the probes' build, so the footprint splits by part:
/// `HALO_BENCH_STAGE=chrome .build/bench/release/HaloApp --replay Fixtures/logs/busy-day.jsonl --replay-instant`,
/// then `footprint <pid>`.
///
/// 1. `graph`: the graph, as the app ships.
/// 2. `sky`: the sky and the grain, without the SpriteKit view.
/// 3. `chrome`: nothing under the chrome. The scene still holds its sprites, and no view draws them.
///
/// The window floats over other windows in such a run. A covered window gives its drawables back, and its
/// footprint is then that of a hidden window.
@MainActor enum BenchStage: String {
    case graph, sky, chrome

    static let asked = ProcessInfo.processInfo.environment["HALO_BENCH_STAGE"].flatMap(BenchStage.init(rawValue:))

    @ViewBuilder static func screen(of shell: Shell, sky: SkyLook) -> some View {
        switch asked {
        case .sky:
            ZStack {
                SkyView(look: sky)
                GrainView(look: sky)
            }
        case .chrome:
            Color.clear
        case .graph, nil:
            ScreenStage(model: shell.model, scene: shell.scene, history: shell.history, sky: sky)
        }
    }

    static func place(_ window: NSWindow) {
        if asked != nil { window.level = .floating }
    }
}
#endif
