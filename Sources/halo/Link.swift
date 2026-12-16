import Foundation

/// `halo link`: links the halo command into ~/.local/bin, so a terminal finds it with no change to PATH.
/// The link points at the halo command inside Halo.app. It writes nothing outside that folder, and it
/// replaces only an older link into Halo.app. Any other file named halo stays.
enum Link {
    enum Found: Equatable {
        case nothing
        case link(to: String)
        case other
    }

    static func run(_ env: Environment) -> Int32 {
        guard let helper = env.paths.helper, isHalo(helper.path) else {
            env.console.err("halo link runs only from the halo command inside Halo.app: Halo.app/Contents/Helpers/halo link")
            return 1
        }
        let link = env.paths.link
        let shown = env.paths.display(link)
        switch found(at: link) {
        case .link(let target) where target == helper.path:
            env.console.out("\(shown) already links to \(helper.path).")
            return 0
        case .link(let target) where isHalo(target): break
        case .nothing: break
        default:
            env.console.err("\(shown) is not a link into Halo.app, so Halo left it in place. Move it away, then run halo link again.")
            return 1
        }
        return make(link, to: helper, env)
    }

    /// A link into Halo.app is Halo's. Uninstall removes only such a link too.
    static func isHalo(_ target: String) -> Bool {
        target.contains("Halo.app/")
    }

    /// What sits at the link's place. A link that points nowhere still counts as a link.
    static func found(at link: URL) -> Found {
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) { return .link(to: target) }
        return (try? FileManager.default.attributesOfItem(atPath: link.path)) == nil ? .nothing : .other
    }

    /// Replaces an older Halo link, if any, with a link to the helper.
    private static func make(_ link: URL, to helper: URL, _ env: Environment) -> Int32 {
        let shown = env.paths.display(link)
        do {
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            if found(at: link) != .nothing { try FileManager.default.removeItem(at: link) }
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: helper.path)
        } catch {
            env.console.err("Could not link \(shown): \(error.localizedDescription)")
            return 1
        }
        env.console.out("Linked \(shown) to \(helper.path).")
        return 0
    }
}
