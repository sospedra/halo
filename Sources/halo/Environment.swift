import Foundation

/// Every place the commands read or write. Tests point each one at a temporary folder.
struct Paths: Sendable {
    var home: URL
    var claudeSettings: URL          // ~/.claude/settings.json
    var managedSettings: URL         // the organization's managed settings
    var dataFolder: URL              // ~/Library/Application Support/Halo
    var config: URL                  // config.json in the data folder
    var socket: URL                  // hub.sock in the data folder
    var socketFolders: [URL]         // Claude Code's inbox sockets
    var claudeBinaries: [URL]        // places the claude command may live, first found wins
    var apps: [URL]                  // places install.sh may put Halo.app
    var link: URL                    // ~/.local/bin/halo
    var helper: URL?                 // this halo command, with links resolved. `halo link` points the link at it

    /// The paths of a Mac whose home folder is `home`, with the data folder the flags named.
    static func standard(home: URL, data folder: DataFolder = .standard) -> Paths {
        let data = folder.url(home: home)
        return Paths(
            home: home,
            claudeSettings: home.appending(path: ".claude/settings.json"),
            managedSettings: URL(filePath: "/Library/Application Support/ClaudeCode/managed-settings.json"),
            dataFolder: data,
            config: data.appending(path: "config.json"),
            socket: data.appending(path: "hub.sock"),
            socketFolders: [URL(filePath: "/tmp/cc-socks"), URL(filePath: "/tmp/cc-socks-\(getuid())")],
            claudeBinaries: [
                home.appending(path: ".local/bin/claude"), home.appending(path: ".claude/local/claude"),
                URL(filePath: "/opt/homebrew/bin/claude"), URL(filePath: "/usr/local/bin/claude"),
            ],
            apps: [URL(filePath: "/Applications/Halo.app"), home.appending(path: "Applications/Halo.app")],
            link: home.appending(path: ".local/bin/halo"),
            helper: Bundle.main.executableURL?.resolvingSymlinksInPath()
        )
    }

    /// A path as a person reads it, with the home folder as ~.
    func display(_ url: URL) -> String {
        let path = url.path
        let root = home.path
        guard path.hasPrefix(root + "/") else { return path }
        return "~" + path.dropFirst(root.count)
    }
}

/// A program to run, with fixed arguments and never through a shell of Halo's own.
struct Run: Sendable, Equatable {
    var program: URL
    var arguments: [String]
    var input = Data()
    var timeout: TimeInterval = 5
}

struct RunResult: Sendable, Equatable {
    var status: Int32
    var output: String
}

/// The answer of the hook server's health route.
struct Probe: Sendable, Equatable {
    var status: Int
    var elapsed: Duration
}

/// What the commands do outside files. Tests replace each call, so they never reach the real app.
struct System: Sendable {
    var run: @Sendable (Run) -> RunResult?               // nil when the program did not start or did not finish
    var probe: @Sendable (HookAddress) -> Probe?         // GET /h/<token>. nil when nothing answers
    var now: @Sendable () -> Date

    static let live = System(run: Runner.run, probe: HealthProbe.get, now: Date.init)
}

/// Where the commands print.
struct Console: Sendable {
    var out: @Sendable (String) -> Void
    var err: @Sendable (String) -> Void

    static let standard = Console(
        out: { print($0) },
        err: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    )
}

struct Environment: Sendable {
    var paths: Paths
    var system: System
    var console: Console

    static func live(_ data: DataFolder = .standard) -> Environment {
        Environment(
            paths: .standard(home: Home.url(), data: data),
            system: .live,
            console: .standard
        )
    }

    var hub: HubClient { HubClient(path: paths.socket.path) }
}
