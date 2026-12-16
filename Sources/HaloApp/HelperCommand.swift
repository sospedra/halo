import Foundation
import HaloUI

/// The halo command inside the bundle, Contents/Helpers/halo, which `scripts/bundle-app` copies there.
/// The status line step runs it by its path, and the link in ~/.local/bin points at it.
enum HelperCommand {
    /// The bundled halo command. A run outside a bundle, such as `swift run`, uses the halo product beside it.
    static func url(_ bundle: Bundle = .main) -> URL? {
        let bundled = bundle.bundleURL.appending(path: "Contents/Helpers/halo")
        let beside = bundle.bundleURL.pathExtension == "app" ? nil : bundle.executableURL?.deletingLastPathComponent().appending(path: "halo")
        let found = [bundled, beside].compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
        return found?.resolvingSymlinksInPath()
    }

    static let link = URL.homeDirectory.appending(path: ".local/bin/halo")

    /// The offer of Settings › Advanced and onboarding step 7. A replay links nothing.
    @MainActor static func offer(_ options: LaunchOptions) -> CommandLinkOffer {
        guard options.replay == nil else { return .unavailable("A replay links no command.") }
        guard let helper = url() else { return .unavailable("This copy of Halo carries no halo command to link.") }
        let status = linked(to: helper) ? CommandLinkOffer.Status.linked("\(CommandLinkOffer.folder)/halo links to Halo.") : .unlinked
        return CommandLinkOffer(status: status) { await run(helper) }
    }

    static func linked(to helper: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == helper.path
    }

    /// Runs `halo link` off the main thread. Its last line says what it did.
    private static func run(_ helper: URL) async -> CommandLinkOffer.Status {
        await Task.detached {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = helper
            process.arguments = ["link"]
            process.standardOutput = pipe
            process.standardError = pipe
            do { try process.run() } catch { return .failed("Halo could not run \(helper.path): \(error.localizedDescription)") }
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            let line = output.split(whereSeparator: \.isNewline).last.map(String.init) ?? "halo link printed nothing."
            return process.terminationStatus == 0 ? .linked(line) : .failed(line)
        }.value
    }
}
