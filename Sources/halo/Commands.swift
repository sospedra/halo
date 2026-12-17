import Foundation
import HaloKit

/// halo, status, update, doctor, setup and uninstall. `statusline` lives in Statusline.swift.
enum Commands {
    enum Request: Equatable {
        case open
        case status(json: Bool)
        case update
        case doctor
        case setup(String)
        case uninstall(purge: Bool)
        case link
        case help
        case unknown(String)
    }

    /// The setting that asks the running app to check for an update and install it now.
    /// The value changes on every request, so each one reaches the app as a new patch.
    static let updateKey = "updates.checkNow"

    /// The owner of notifications (chart 8). No provider lists notifications as a setup step: the choice halo takes them.
    static let ownerKey = "notifications.owner"

    /// The command line as the halo command gets it. `--dev` and `--data <folder>` name the data folder.
    static func main(_ arguments: [String]) -> Int32 {
        guard let invocation = Invocation.parse(arguments) else {
            return usage(arguments.joined(separator: " "), .live())
        }
        if invocation.arguments.first == "statusline" {
            return Statusline.run(folder: invocation.data.url(home: Home.url()))
        }
        return run(invocation.arguments, .live(invocation.data))
    }

    static func run(_ arguments: [String], _ env: Environment) -> Int32 {
        switch parse(arguments) {
        case .open: open(env)
        case .status(json: false): Status.printTable(env)
        case .status(json: true): Status.printWorld(env)
        case .update: update(env)
        case .doctor: Doctor.run(env)
        case .setup(let step): setup(step, env)
        case .uninstall(let purge): uninstall(purge: purge, env)
        case .link: Link.run(env)
        case .help: help(env.console.out)
        case .unknown(let text): usage(text, env)
        }
    }

    static func parse(_ arguments: [String]) -> Request {
        let options = Set(arguments.dropFirst())
        switch (arguments.first, options) {
        case (nil, []): return .open
        case ("status", []): return .status(json: false)
        case ("status", ["--json"]): return .status(json: true)
        case ("update", []): return .update
        case ("doctor", []): return .doctor
        case ("uninstall", []): return .uninstall(purge: false)
        case ("uninstall", ["--purge"]): return .uninstall(purge: true)
        case ("setup", _) where arguments.count == 2: return .setup(arguments[1])
        case ("link", []): return .link
        case ("help", []), ("--help", []), ("-h", []): return .help
        default: return .unknown(arguments.joined(separator: " "))
        }
    }

    // MARK: - Commands

    /// Opens the window, or brings the running app to the front.
    static func open(_ env: Environment) -> Int32 {
        let opened = env.system.run(Run(program: URL(filePath: "/usr/bin/open"), arguments: ["-b", Uninstall.bundleID]))
        guard opened?.status == 0 else {
            env.console.err("Halo is not installed. Install it with: curl -fsSL https://github.com/sospedra/halo/releases/latest/download/install.sh | sh")
            return 1
        }
        return 0
    }

    /// The data goes only after every other step went well.
    static func uninstall(purge: Bool, _ env: Environment) -> Int32 {
        let status = Uninstall.run(env)
        guard status == 0 else { return status }
        return purge ? Uninstall.purge(env) : Uninstall.keep(env)
    }

    static func update(_ env: Environment) -> Int32 {
        let request = Setting(key: updateKey, value: .number(env.system.now().timeIntervalSince1970))
        return HubCall.send(.set(request), env, done: "Halo checks for an update now, and installs one if it finds it.")
    }

    /// Turns a setup step on through the running app (chart 13). Doctor names it as the fix of a missing step.
    /// The notifications step sets the owner to halo (chart 8), which takes them while Halo runs.
    static func setup(_ step: String, _ env: Environment) -> Int32 {
        guard ClaudeSetup.steps.contains(step) else {
            return usage("setup \(step)", env)
        }
        guard step != "notifications" else {
            let owner = Setting(key: ownerKey, value: .text("halo"))
            return HubCall.send(.set(owner), env, done: "Halo takes Claude Code's notifications while it runs, and gives them back when it quits.")
        }
        let on = Setting(key: ClaudeSetup.switchKey(step), value: .bool(true))
        return HubCall.send(.set(on), env, done: "Halo applies the \(step) step now. Run halo doctor to check it.")
    }

    static func usage(_ text: String, _ env: Environment) -> Int32 {
        env.console.err("halo: unknown command \"\(text)\".")
        _ = help(env.console.err)
        return 2
    }

    static func help(_ write: @Sendable (String) -> Void) -> Int32 {
        [
            "Usage: halo [--dev | --data <folder>] [command]",
            "  (none)            Open the Halo window",
            "  status [--json]   Print the live sessions with state, wait time and cost. --json prints the World",
            "  update            Check for an update and install it now",
            "  doctor            Check Halo's setup. Changes nothing",
            "  setup <step>      Apply a setup step: hooks, statusLine or notifications",
            "  uninstall         Revert the setup steps, remove the login item, the app and the link",
            "  uninstall --purge Also remove Halo's data",
            "  link              Link this command into ~/.local/bin",
            "  statusline        The status line tap. Claude Code runs it",
            "  --dev             Use the dev build's data folder, Halo-dev, and its port",
            "  --data <folder>   Use the data folder given",
        ].forEach(write)
        return 0
    }
}
