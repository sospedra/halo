#if HALO_BENCH
import Foundation
import HaloClaudeCode
import HaloKit
import HaloRuntime
import HaloSystem
import HaloUI

/// The core of a probe, built the way `Core` builds the app's: the runtime with the real reducer, on a store
/// in the probe's work folder, with the system clock and a 100 ms flush.
struct BenchCore {
    let runtime: Runtime
    let hub: LocalHub

    init(store: URL, providers: [any AgentProvider], notifier: (any Notifier)? = nil) throws {
        var parts = Runtime.Parts(reduce: HaloKit.reduce, journal: try SQLiteStore(at: store), scheduler: SystemScheduler())
        parts.providers = ProviderRegistry(providers)
        if let notifier { parts.notifier = notifier }
        runtime = Runtime(parts)
        hub = LocalHub(runtime)
    }

    /// True once chart 10 is live: every provider reported its first scan.
    func isLive() async -> Bool {
        WorldFacts(await runtime.world, looks: ChartLooks()).isLive
    }

    func isHooked() async -> Bool {
        WorldFacts(await runtime.world, looks: ChartLooks()).link == .hooked
    }
}

/// A home folder for Claude Code inside the work folder: settings with Claude Code's own notices off,
/// so Halo owns them (C7), and the M0 transcripts laid out as sessions of one project.
struct BenchHome {
    static let token = "0123456789abcdef0123456789abcdef"
    static let project = "-Users-dev-code-lantern"

    let folder: URL
    let paths: ClaudePaths

    init(_ folder: URL) throws {
        let claude = folder.appending(path: ".claude")
        self.folder = folder
        paths = ClaudePaths(
            claudeFolder: claude, settingsFile: claude.appending(path: "settings.json"),
            managedSettingsFile: folder.appending(path: "managed-settings.json"),
            projectsFolders: [claude.appending(path: "projects")], sessionsFolder: claude.appending(path: "sessions"),
            socketFolders: [folder.appending(path: "socks")], rosterFile: claude.appending(path: "daemon/roster.json"),
            binaries: [folder.appending(path: "bin/claude")], offsetsFile: folder.appending(path: "offsets.json")
        )
        let manager = FileManager.default
        try manager.createDirectory(at: paths.projectsFolders[0].appending(path: Self.project), withIntermediateDirectories: true)
        try manager.createDirectory(at: paths.sessionsFolder, withIntermediateDirectories: true)
        let off: [String: Any] = ["preferredNotifChannel": "notifications_disabled", "inputNeededNotifEnabled": false, "agentPushNotifEnabled": false]
        try JSONSerialization.data(withJSONObject: off).write(to: paths.settingsFile)
    }

    func provider() -> ClaudeCodeProvider {
        ClaudeCodeProvider(options: ClaudeCodeOptions(paths: paths, port: 0, token: Self.token, roster: { _ in nil }))
    }

    /// Waits for the first scan, then applies the hooks step as the person approves it in onboarding,
    /// and waits until the core is live with the link hooked. The step needs the port the server bound.
    static func hook(_ provider: ClaudeCodeProvider, of core: BenchCore) async throws {
        try await Measure.wait(for: "a live core and a bound server") { await core.isLive() && provider.hookPort != nil }
        guard let hooks = await provider.setupSteps().first(where: { $0.id == "hooks" }) else { return }
        try await provider.apply(hooks)
        try await Measure.wait(for: "the hooked link") { await core.isHooked() }
    }

    /// The M0 transcripts as `copies` sessions each, cut to the first `fraction` of their lines.
    /// Returns the files and their remaining lines, for a probe that appends them later.
    func layTranscripts(from fixtures: URL, copies: Int, fraction: Double) throws -> [(URL, Data)] {
        let names = ["subagents.jsonl", "peer-message.jsonl", "fork-ai-title.jsonl"]
        var rest: [(URL, Data)] = []
        for name in names {
            let text = try String(contentsOf: fixtures.appending(path: "0b/transcripts/\(name)"), encoding: .utf8)
            let original = Self.sessionID(in: text)
            for copy in 0..<copies {
                let session = String(format: "%08x-0000-4000-8000-%012x", copy, name.count * 1_000 + copy)
                let lines = text.replacingOccurrences(of: original, with: session).split(separator: "\n", omittingEmptySubsequences: true)
                let cut = Int(Double(lines.count) * fraction)
                let file = paths.projectsFolders[0].appending(path: "\(Self.project)/\(session).jsonl")
                try Data((lines[..<cut].joined(separator: "\n") + "\n").utf8).write(to: file)
                rest.append((file, Data((lines[cut...].joined(separator: "\n") + "\n").utf8)))
            }
        }
        return rest
    }

    private static func sessionID(in text: String) -> String {
        guard let range = text.range(of: #""sessionId": ""#) else { return "" }
        return String(text[range.upperBound...].prefix(36))
    }
}
#endif
