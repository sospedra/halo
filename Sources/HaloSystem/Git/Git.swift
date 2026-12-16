import Foundation
import HaloKit

/// Git as SourceControl. The branch comes from .git/HEAD. The review comes from `gh pr view`,
/// run with fixed arguments and no shell.
public struct Git: SourceControl {
    /// The fixed arguments of the review command.
    public static let reviewArguments = ["pr", "view", "--json", "number,statusCheckRollup"]

    private let gh: URL?
    private let runner: any CommandRunner

    /// `gh` nil turns reviews off. By default it is the first gh on PATH or in the usual install folders.
    public init(gh: URL? = Git.locateGh(), runner: any CommandRunner = Subprocess()) {
        self.gh = gh
        self.runner = runner
    }

    public func branch(in folder: String) async -> String? {
        GitHead.branch(in: folder)
    }

    public func review(in folder: String) async -> Review? {
        guard let gh else { return nil }
        let output = await runner.run(gh, Self.reviewArguments, in: URL(filePath: folder))
        guard let output, output.status == 0 else { return nil }
        return ReviewReading.review(from: output.output)
    }

    /// The first executable gh in PATH, then in the Homebrew folders and ~/.local/bin.
    /// An app that launchd starts has a short PATH, so the fixed folders come after it.
    public static func locateGh(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let fixed = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin"]
        return (path + fixed)
            .map { URL(filePath: $0).appending(path: "gh") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
