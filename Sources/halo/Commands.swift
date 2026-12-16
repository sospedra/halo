import Foundation

/// halo, status, update, doctor and uninstall. WP-2F fills it.
enum Commands {
    static func run(_ arguments: [String]) -> Int32 {
        FileHandle.standardError.write(Data("halo: no command is built yet.\n".utf8))
        return 0
    }
}
