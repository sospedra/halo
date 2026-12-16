import Foundation
import HaloKit

/// The checks of § Doctor checks, in order. Each one reads the gathered facts and returns one finding.
enum DoctorChecks {
    static let all: [@Sendable (DoctorFacts) -> Finding] = [
        halo, claude, hooks, hookPolicy, hookServer, socketFolders, recentHook, statusLine, notificationPermission,
        crossSession,
    ]

    static let minimum = [2, 1, 224]

    /// The person turned this step off in Halo's setup, so its change is not expected.
    static func isOff(_ step: String, _ facts: DoctorFacts) -> Bool {
        facts.world?.settings[ClaudeSetup.switchKey(step)] == .bool(false)
    }

    static func settingsFile(_ facts: DoctorFacts) -> String {
        facts.paths.display(facts.paths.claudeSettings)
    }

    // MARK: - Halo and Claude Code

    static func halo(_ facts: DoctorFacts) -> Finding {
        let socket = facts.paths.display(facts.paths.socket)
        guard facts.world != nil else { return .fail("Halo", "nothing answers on \(socket)", fix: "halo") }
        return .ok("Halo", "answers on \(socket)")
    }

    static func claude(_ facts: DoctorFacts) -> Finding {
        guard let text = facts.version else {
            return .fail("Claude Code", "no claude command found", fix: "install Claude Code 2.1.224 or later")
        }
        guard let found = version(text) else {
            return .fail("Claude Code", "claude --version printed \"\(text)\"", fix: "claude update")
        }
        let shown = found.map(String.init).joined(separator: ".")
        guard !found.lexicographicallyPrecedes(minimum) else {
            return .fail("Claude Code", "version \(shown) is older than 2.1.224", fix: "claude update")
        }
        return .ok("Claude Code", "version \(shown)")
    }

    /// The version at the start of "2.1.348 (Claude Code)".
    static func version(_ text: String) -> [Int]? {
        guard let word = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let numbers = word.split(separator: ".").map { Int($0) }
        guard numbers.count == 3, !numbers.contains(nil) else { return nil }
        return numbers.compactMap { $0 }
    }

    // MARK: - Hooks

    static func hooks(_ facts: DoctorFacts) -> Finding {
        let file = settingsFile(facts)
        guard !isOff("hooks", facts) else { return .skip("hooks", "the hooks step is off in Halo's setup") }
        switch facts.settings {
        case .missing: return .fail("hooks", "\(file) does not exist", fix: "halo setup hooks")
        case .broken: return .fail("hooks", "\(file) does not parse as a JSON object", fix: "correct the JSON in \(file)")
        case .object(let settings): return hookEntries(settings, facts)
        }
    }

    static func hookEntries(_ settings: Fields, _ facts: DoctorFacts) -> Finding {
        let file = settingsFile(facts)
        guard settings["hooks"] == nil || settings["hooks"]?.object != nil else {
            return .fail("hooks", "the hooks key of \(file) is not an object", fix: "correct the JSON in \(file)")
        }
        guard let address = facts.config.address else {
            return .fail("hooks", "config.json has no port and token", fix: "halo setup hooks")
        }
        let missing = ClaudeSetup.missingEvents(in: settings, address)
        let total = ClaudeSetup.entries(address).count
        guard missing.isEmpty else {
            let detail = "\(missing.count) of \(total) entries missing in \(file): \(missing.joined(separator: ", "))"
            return .fail("hooks", detail, fix: "halo setup hooks")
        }
        return .ok("hooks", "all \(total) entries in \(file), port \(address.port)")
    }

    static func hookPolicy(_ facts: DoctorFacts) -> Finding {
        let managed = facts.paths.display(facts.paths.managedSettings)
        if facts.managed.fields["allowManagedHooksOnly"]?.bool == true {
            let fix = "ask your admin to add Halo's hook block to \(managed)"
            return .fail("hook policy", "a managed policy allows only managed hooks", fix: fix)
        }
        let file = settingsFile(facts)
        if facts.settings.fields["disableAllHooks"]?.bool == true {
            return .fail("hook policy", "disableAllHooks is on in \(file)", fix: "delete disableAllHooks from \(file)")
        }
        return .ok("hook policy", "user hooks are allowed")
    }

    static func hookServer(_ facts: DoctorFacts) -> Finding {
        guard let address = facts.config.address else {
            return .fail("hook server", "config.json has no port and token", fix: "halo")
        }
        let place = "127.0.0.1:\(address.port)"
        guard let probe = facts.probe else { return .fail("hook server", "nothing answers on \(place)", fix: "halo") }
        guard probe.status == 200 else {
            let detail = "\(place) answered \(probe.status), so another program holds the port"
            return .fail("hook server", detail, fix: "pick another port in Halo's Settings, Advanced")
        }
        let shown = milliseconds(probe.elapsed)
        guard probe.elapsed <= .milliseconds(5) else {
            return .fail("hook server", "\(place) answered in \(shown), over 5 ms", fix: "quit Halo, then run: halo")
        }
        return .ok("hook server", "\(place) answered in \(shown)")
    }

    static func milliseconds(_ duration: Duration) -> String {
        let (seconds, attoseconds) = duration.components
        return String(format: "%.1f ms", Double(seconds) * 1000 + Double(attoseconds) / 1e15)
    }

    // MARK: - Sources

    static func socketFolders(_ facts: DoctorFacts) -> Finding {
        let present = facts.folders.filter { $0.access != .absent }
        if let blocked = present.first(where: { $0.access == .unreadable }) {
            let shown = facts.paths.display(blocked.url)
            return .fail("socket folders", "\(shown) is not readable", fix: "chmod u+rx \(shown)")
        }
        guard !present.isEmpty else { return .ok("socket folders", "none yet, Claude Code makes one with its first session") }
        return .ok("socket folders", present.map { facts.paths.display($0.url) }.joined(separator: ", ") + " readable")
    }

    /// Only the provider knows when its last hook arrived, and hub.sock serves no provider health yet.
    static func recentHook(_ facts: DoctorFacts) -> Finding {
        .skip("recent hook", "needs the provider's health over hub.sock")
    }

    static func statusLine(_ facts: DoctorFacts) -> Finding {
        guard !isOff("statusLine", facts) else { return .skip("status line", "the status line step is off in Halo's setup") }
        let file = settingsFile(facts)
        guard ClaudeSetup.isTap(facts.settings.fields["statusLine"]) else {
            return .fail("status line", "\(file) does not run halo statusline", fix: "halo setup statusLine")
        }
        guard let command = ClaudeSetup.command(of: facts.config.savedStatusLine) else {
            return .ok("status line", "the tap is in place, with no saved command")
        }
        guard let result = facts.savedCommand, result.status == 0 else {
            let outcome = facts.savedCommand.map { "exits with \($0.status)" } ?? "does not finish within 2 s"
            return .fail("status line", "the saved command \(outcome)", fix: "run it by hand to see the error: \(command)")
        }
        return .ok("status line", "the tap is in place and the saved command runs")
    }

    /// The app holds the permission, and hub.sock does not report it yet.
    static func notificationPermission(_ facts: DoctorFacts) -> Finding {
        .skip("notification permission", "needs the app's own check over hub.sock")
    }

    /// The auth line's token proves a message comes from the session's own side. crossSessionInbound may override it.
    static func crossSession(_ facts: DoctorFacts) -> Finding {
        let places = [(facts.paths.claudeSettings, facts.settings), (facts.paths.managedSettings, facts.managed)]
        let setIn = places.first { _, file in file.fields["crossSessionInbound"].map { $0 != .null } ?? false }
        guard let (url, _) = setIn else { return .ok("crossSessionInbound", "not set, so the token proof holds") }
        let file = facts.paths.display(url)
        return .fail("crossSessionInbound", "set in \(file), so it may override the token proof", fix: "delete crossSessionInbound from \(file)")
    }
}
