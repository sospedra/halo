import Foundation
import HaloKit

/// One line of `halo doctor`. A failure carries the command or the step that fixes it.
struct Finding: Sendable, Equatable {
    enum Mark: String, Sendable { case ok, fail, skip }

    var mark: Mark
    var name: String
    var detail: String
    var fix: String?

    static func ok(_ name: String, _ detail: String) -> Finding {
        Finding(mark: .ok, name: name, detail: detail)
    }

    static func fail(_ name: String, _ detail: String, fix: String) -> Finding {
        Finding(mark: .fail, name: name, detail: detail, fix: fix)
    }

    static func skip(_ name: String, _ detail: String) -> Finding {
        Finding(mark: .skip, name: name, detail: detail)
    }

    var line: String {
        let mark = self.mark.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0)
        return mark + name + ": " + detail + (fix.map { ". Fix: \($0)" } ?? "")
    }
}

/// An inbox socket folder as the doctor found it.
struct Folder: Sendable, Equatable {
    enum Access: Sendable { case absent, readable, unreadable }
    var url: URL
    var access: Access
}

/// Everything the checks read, gathered once. The checks themselves are pure.
struct DoctorFacts: Sendable {
    var paths: Paths
    var world: World?                        // nil when Halo does not answer on hub.sock
    var settings: JSONFile
    var managed: JSONFile
    var config: HaloConfig
    var version: String?                     // what `claude --version` printed. nil when no claude command exists
    var probe: Probe?                        // the hook server's health route
    var folders: [Folder]
    var savedCommand: RunResult?             // the saved status line command, run when the tap is in place
    var health: [ProviderID: [Check]]?       // the checks the app and its providers report. nil when Halo does not answer
}

/// `halo doctor`: runs every check of § Doctor checks, changes nothing, exits 1 on a failure.
enum Doctor {
    static func run(_ env: Environment) -> Int32 {
        let facts = gather(env)
        let findings = DoctorChecks.all.map { $0(facts) } + DoctorChecks.providers(facts)
        findings.map(\.line).forEach(env.console.out)
        let count = { (mark: Finding.Mark) in findings.filter { $0.mark == mark }.count }
        env.console.out("\(count(.ok)) passed, \(count(.fail)) failed, \(count(.skip)) skipped.")
        return count(.fail) == 0 ? 0 : 1
    }

    static func gather(_ env: Environment) -> DoctorFacts {
        let paths = env.paths
        let settings = JSONFile.read(paths.claudeSettings)
        let config = HaloConfig.read(paths.config)
        return DoctorFacts(
            paths: paths,
            world: try? env.hub.world(),
            settings: settings,
            managed: JSONFile.read(paths.managedSettings),
            config: config,
            version: claudeVersion(paths, env.system),
            probe: config.address.flatMap(env.system.probe),
            folders: paths.socketFolders.map(folder),
            savedCommand: savedCommand(settings, config, env.system),
            health: try? env.hub.health()
        )
    }

    static func claudeVersion(_ paths: Paths, _ system: System) -> String? {
        guard let binary = paths.claudeBinaries.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            return nil
        }
        let output = system.run(Run(program: binary, arguments: ["--version"]))?.output ?? ""
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Runs the person's saved status line command as Claude Code does: through sh, with a JSON object on stdin.
    static func savedCommand(_ settings: JSONFile, _ config: HaloConfig, _ system: System) -> RunResult? {
        guard ClaudeSetup.isTap(settings.fields["statusLine"]),
              let command = ClaudeSetup.command(of: config.savedStatusLine) else { return nil }
        return system.run(Run(program: URL(filePath: "/bin/sh"), arguments: ["-c", command], input: Data("{}".utf8), timeout: 2))
    }

    static func folder(_ url: URL) -> Folder {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else {
            return Folder(url: url, access: .absent)
        }
        let listed = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil
        return Folder(url: url, access: listed ? .readable : .unreadable)
    }
}
