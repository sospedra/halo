import Foundation

/// Reads the branch from .git/HEAD. No git process runs.
enum GitHead {
    /// The branch checked out in `folder` or a folder above it. A detached head gives its short hash.
    static func branch(in folder: String) -> String? {
        guard let gitDirectory = gitDirectory(above: folder) else { return nil }
        guard let head = try? String(contentsOfFile: gitDirectory + "/HEAD", encoding: .utf8) else { return nil }
        return name(ofHead: head)
    }

    /// The git directory of the nearest repository at or above `folder`.
    /// A worktree or a submodule has a .git file that names its git directory.
    static func gitDirectory(above folder: String) -> String? {
        var current = (folder as NSString).standardizingPath
        while true {
            if let found = resolve(dotGit: current + "/.git") { return found }
            let parent = (current as NSString).deletingLastPathComponent
            guard parent != current, !parent.isEmpty else { return nil }
            current = parent
        }
    }

    private static func resolve(dotGit path: String) -> String? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return nil }
        if isFolder.boolValue { return path }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return linkedDirectory(text, from: (path as NSString).deletingLastPathComponent)
    }

    /// "gitdir: <path>", with a relative path read from the folder that holds the .git file.
    private static func linkedDirectory(_ text: String, from folder: String) -> String? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("gitdir:") else { return nil }
        let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        let absolute = target.hasPrefix("/") ? target : folder + "/" + target
        return (absolute as NSString).standardizingPath
    }

    /// "ref: refs/heads/main" gives "main". A bare object hash gives its first 7 characters.
    static func name(ofHead text: String) -> String? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("ref:") {
            let ref = line.dropFirst("ref:".count).trimmingCharacters(in: .whitespaces)
            return ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
        }
        let isHash = (40...64).contains(line.count) && line.allSatisfy(\.isHexDigit)
        return isHash ? String(line.prefix(7)) : nil
    }
}
