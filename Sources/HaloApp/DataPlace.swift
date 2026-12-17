import Foundation
import HaloClaudeCode

/// Where one run keeps its database, config and transcript offsets. A replay keeps them in a temporary folder.
struct DataPlace {
    let folder: URL
    let temporary: Bool

    var database: URL { folder.appending(path: "halo.db") }
    var config: URL { folder.appending(path: "config.json") }
    var offsets: URL { folder.appending(path: "offsets.json") }

    static func of(_ options: LaunchOptions) -> DataPlace {
        if options.replay != nil {
            return DataPlace(folder: .temporaryDirectory.appending(path: "halo-replay-\(UUID().uuidString)"), temporary: true)
        }
        return DataPlace(folder: .applicationSupportDirectory.appending(path: options.dev ? "Halo-dev" : "Halo"), temporary: false)
    }

    /// Removes a temporary folder. A kept folder stays.
    func clean() {
        guard temporary else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}

/// The app's name for the provider's config.json.
typealias AppConfig = HookConfig
