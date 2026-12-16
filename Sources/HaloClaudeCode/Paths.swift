import Foundation

/// Every place the provider reads or writes. All are injected, so tests run on temporary folders.
public struct ClaudePaths: Sendable {
    public var claudeFolder: URL            // ~/.claude
    public var settingsFile: URL            // ~/.claude/settings.json
    public var managedSettingsFile: URL     // the organization's managed settings
    public var projectsFolders: [URL]       // transcripts, one folder per project
    public var sessionsFolder: URL          // ~/.claude/sessions/<pid>.json
    public var socketFolders: [URL]         // inbox sockets, /tmp/cc-socks/<pid>.sock (decision 9.6)
    public var rosterFile: URL              // ~/.claude/daemon/roster.json
    public var binaries: [URL]              // places the claude command may live, first found wins
    public var offsetsFile: URL?            // where transcript offsets persist. nil keeps them in memory

    public init(
        claudeFolder: URL, settingsFile: URL, managedSettingsFile: URL, projectsFolders: [URL],
        sessionsFolder: URL, socketFolders: [URL], rosterFile: URL, binaries: [URL], offsetsFile: URL? = nil
    ) {
        self.claudeFolder = claudeFolder
        self.settingsFile = settingsFile
        self.managedSettingsFile = managedSettingsFile
        self.projectsFolders = projectsFolders
        self.sessionsFolder = sessionsFolder
        self.socketFolders = socketFolders
        self.rosterFile = rosterFile
        self.binaries = binaries
        self.offsetsFile = offsetsFile
    }

    /// The paths of a Mac whose home folder is `home`, with sockets under `temporary`.
    public static func standard(home: URL, temporary: URL = URL(filePath: "/tmp"), user: UInt32 = getuid()) -> ClaudePaths {
        let claude = home.appending(path: ".claude")
        return ClaudePaths(
            claudeFolder: claude,
            settingsFile: claude.appending(path: "settings.json"),
            managedSettingsFile: URL(filePath: "/Library/Application Support/ClaudeCode/managed-settings.json"),
            projectsFolders: [claude.appending(path: "projects")],
            sessionsFolder: claude.appending(path: "sessions"),
            socketFolders: [temporary.appending(path: "cc-socks"), temporary.appending(path: "cc-socks-\(user)")],
            rosterFile: claude.appending(path: "daemon/roster.json"),
            binaries: [
                home.appending(path: ".local/bin/claude"), claude.appending(path: "local/claude"),
                URL(filePath: "/opt/homebrew/bin/claude"), URL(filePath: "/usr/local/bin/claude"),
            ]
        )
    }

    /// The first claude command that exists.
    var binary: URL? {
        binaries.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}

/// How the provider runs.
public struct ClaudeCodeOptions: Sendable {
    public var paths: ClaudePaths
    public var port: UInt16                          // the hook server port. 0 takes any free port
    public var token: String                         // the secret path segment of every hook URL
    public var holdLimit: Duration                   // a held PermissionRequest passes after this long
    public var window: TimeInterval                  // transcripts older than this are not indexed
    public var now: @Sendable () -> Date
    public var roster: @Sendable (URL) async -> Data? // runs `claude agents --json --all` with the binary at the URL
    /// Tokens a New token in Settings replaced. Applying the hooks step removes their entries too.
    public var retiredTokens: [String] = []

    public init(
        paths: ClaudePaths, port: UInt16, token: String, holdLimit: Duration = .seconds(600),
        window: TimeInterval = 30 * 86_400, now: @escaping @Sendable () -> Date = Date.init,
        roster: @escaping @Sendable (URL) async -> Data? = Roster.run
    ) {
        self.paths = paths
        self.port = port
        self.token = token
        self.holdLimit = holdLimit
        self.window = window
        self.now = now
        self.roster = roster
    }
}
