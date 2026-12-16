import Foundation
import HaloKit
import HaloSystem
import XCTest

/// Branch tests use temporary repositories only. Review tests use a fake runner and recorded gh output.
final class GitTests: XCTestCase {
    private let git = Git(gh: nil)

    /// Git with no user or system configuration, so no hook or setting of this Mac runs.
    @discardableResult
    private func git(_ arguments: [String], in folder: URL) throws -> String {
        try runCommand("/usr/bin/git", ["-C", folder.path] + arguments, environment: [
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "dev", "GIT_AUTHOR_EMAIL": "dev@example.invalid",
            "GIT_COMMITTER_NAME": "dev", "GIT_COMMITTER_EMAIL": "dev@example.invalid",
        ])
    }

    private func repository() throws -> URL {
        let folder = try temporaryFolder()
        try git(["init", "-q", "-b", "main"], in: folder)
        try git(["commit", "-q", "--allow-empty", "-m", "start"], in: folder)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    // MARK: - Branch

    func test_gitReadsBranchFromHead() async throws {
        let repository = try repository()
        try git(["switch", "-q", "-c", "feature/glass-toolbar"], in: repository)
        let deep = repository.appending(path: "Sources/Graph")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)

        let atRoot = await git.branch(in: repository.path)
        let below = await git.branch(in: deep.path)
        XCTAssertEqual(atRoot, "feature/glass-toolbar")
        XCTAssertEqual(below, "feature/glass-toolbar")
    }

    func test_gitReadsBranchOfALinkedWorktree() async throws {
        let repository = try repository()
        let worktree = repository.deletingLastPathComponent().appending(path: repository.lastPathComponent + "-side")
        addTeardownBlock { try? FileManager.default.removeItem(at: worktree) }
        try git(["worktree", "add", "-q", "-b", "side", worktree.path], in: repository)

        let inWorktree = await git.branch(in: worktree.path)
        let inMain = await git.branch(in: repository.path)
        XCTAssertEqual(inWorktree, "side")
        XCTAssertEqual(inMain, "main")
    }

    func test_gitReadsDetachedHeadAsShortHash() async throws {
        let repository = try repository()
        try git(["checkout", "-q", "--detach"], in: repository)
        let hash = try git(["rev-parse", "HEAD"], in: repository)

        let branch = await git.branch(in: repository.path)
        XCTAssertEqual(branch, String(hash.prefix(7)))
    }

    func test_gitFindsNoBranchOutsideARepository() async throws {
        let folder = try temporaryFolder()
        let branch = await git.branch(in: folder.path)
        XCTAssertNil(branch)
    }

    // MARK: - Review

    private func review(answer: CommandOutput?) async -> (Review?, FakeRunner) {
        let runner = FakeRunner(answer: answer)
        let git = Git(gh: URL(filePath: "/usr/local/bin/gh"), runner: runner)
        return (await git.review(in: "/tmp/LANTERN"), runner)
    }

    private func recorded(_ name: String) throws -> CommandOutput {
        CommandOutput(status: 0, output: try Data(contentsOf: fixtures.appending(path: "1e/gh/\(name).json")))
    }

    func test_reviewRunsGhWithFixedArgumentsInTheProjectFolder() async throws {
        let (_, runner) = await review(answer: try recorded("pr-view-passed"))
        let call = try XCTUnwrap(runner.calls.first)
        XCTAssertEqual(call.executable.path, "/usr/local/bin/gh")
        XCTAssertEqual(call.arguments, ["pr", "view", "--json", "number,statusCheckRollup"])
        XCTAssertEqual(call.folder?.path, "/tmp/LANTERN")
    }

    func test_reviewPassesWhenEveryCheckPassesOrIsSkipped() async throws {
        let (review, _) = await review(answer: try recorded("pr-view-passed"))
        XCTAssertEqual(review, Review(number: 42, checks: .passed))
    }

    func test_reviewFailsWhenOneCheckFails() async throws {
        let (review, _) = await review(answer: try recorded("pr-view-failed"))
        XCTAssertEqual(review, Review(number: 43, checks: .failed))
    }

    func test_reviewIsPendingWhileOneCheckRuns() async throws {
        let (review, _) = await review(answer: try recorded("pr-view-pending"))
        XCTAssertEqual(review, Review(number: 44, checks: .pending))
    }

    func test_reviewHasNoChecksWhenTheRollupIsEmpty() async throws {
        let (review, _) = await review(answer: try recorded("pr-view-no-checks"))
        XCTAssertEqual(review, Review(number: 45, checks: .none))
    }

    func test_reviewIsNilWhenTheBranchHasNoPullRequest() async throws {
        let (review, _) = await review(answer: CommandOutput(status: 1, output: Data()))
        XCTAssertNil(review)
    }

    func test_reviewIsNilWhenGhCannotRun() async throws {
        let (review, _) = await review(answer: nil)
        XCTAssertNil(review)
    }

    func test_reviewIsNilWithoutGh() async throws {
        let review = await git.review(in: "/tmp/LANTERN")
        XCTAssertNil(review)
    }
}

/// Records each command and answers with one fixed output.
final class FakeRunner: CommandRunner, @unchecked Sendable {
    struct Call {
        var executable: URL
        var arguments: [String]
        var folder: URL?
    }

    private let lock = NSLock()
    private var log: [Call] = []
    private let answer: CommandOutput?

    init(answer: CommandOutput?) {
        self.answer = answer
    }

    var calls: [Call] { lock.withLock { log } }

    func run(_ executable: URL, _ arguments: [String], in folder: URL?) async -> CommandOutput? {
        lock.withLock { log.append(Call(executable: executable, arguments: arguments, folder: folder)) }
        return answer
    }
}
