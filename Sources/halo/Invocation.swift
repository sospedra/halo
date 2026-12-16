import Foundation

/// The data folder a command reads: Halo's own, the dev build's with `--dev`, or any folder with `--data <folder>`.
/// The dev app keeps its port in its own config.json, so `--dev` reaches it on that port.
enum DataFolder: Equatable {
    case standard
    case dev
    case folder(URL)

    func url(home: URL) -> URL {
        switch self {
        case .standard: home.appending(path: "Library/Application Support/Halo")
        case .dev: home.appending(path: "Library/Application Support/Halo-dev")
        case .folder(let url): url
        }
    }
}

/// One run of the halo command: the data folder its flags name, and the other arguments in order.
/// `--dev` and `--data <folder>` may stand anywhere, so the status line step can put `--data` after `statusline`.
struct Invocation: Equatable {
    var data = DataFolder.standard
    var arguments: [String] = []

    /// Nil when `--data` has no folder after it.
    static func parse(_ arguments: [String]) -> Invocation? {
        var invocation = Invocation()
        var rest = arguments[...]
        while let word = rest.popFirst() {
            switch word {
            case "--dev": invocation.data = .dev
            case "--data":
                guard let folder = rest.popFirst() else { return nil }
                invocation.data = .folder(folderURL(folder))
            default: invocation.arguments.append(word)
            }
        }
        return invocation
    }

    /// A relative folder counts from the folder the command runs in.
    static func folderURL(_ path: String) -> URL {
        URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory, relativeTo: .currentDirectory())
            .absoluteURL.standardizedFileURL
    }
}

/// The home folder: HOME, as Claude Code and a terminal pass it, else the account's own.
enum Home {
    static func url(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["HOME"].map { URL(filePath: $0, directoryHint: .isDirectory) } ?? URL(filePath: NSHomeDirectory())
    }
}
