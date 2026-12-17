import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// Finding 18: the resume prompt follows `--bg` with no `--`, so "- fix the tests" read as an option.
/// M0 fact 10 shows that `--` before the prompt starts a copy, so it cannot be the fix.
final class Review18Tests: XCTestCase {
    func test_review18_resumePromptWithALeadingDashIsNeverAnOption() async throws {
        let harness = try await SessionRig.start(self, socket: false)
        let launcher = FakeLauncher()
        for prompt in ["- fix the tests", "--help", "-"] {
            let resumed = await ClaudeRunner.$current.withValue(launcher.runner) {
                await harness.provider.perform(.resume(SessionRig.node, prompt: prompt))
            }
            let delivered = await ClaudeRunner.$current.withValue(launcher.runner) {
                await harness.provider.perform(.deliver(SessionRig.node, text: prompt))
            }
            XCTAssertEqual([resumed, delivered], [.done, .done])
        }
        XCTAssertEqual(launcher.runs.count, 6)
        for run in launcher.runs {
            XCTAssertEqual(Array(run.arguments.prefix(3)), ["--resume", SessionRig.session, "--bg"])
            XCTAssertEqual(run.arguments.count, 4, "decision 9.10: no other flag, not even --")
            XCTAssertFalse(run.arguments[3].hasPrefix("-"), run.arguments[3])
        }
        let prompts = launcher.runs.map { $0.arguments[3].trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(prompts, ["- fix the tests", "- fix the tests", "--help", "--help", "-", "-"])
    }

    /// A prompt that does not start with a dash goes unchanged.
    func test_review18_otherPromptsStayAsTyped() async throws {
        let harness = try await SessionRig.start(self, socket: false)
        let launcher = FakeLauncher()
        _ = await ClaudeRunner.$current.withValue(launcher.runner) {
            await harness.provider.perform(.resume(SessionRig.node, prompt: "fix the tests - now"))
        }
        XCTAssertEqual(launcher.runs.map(\.arguments), [["--resume", SessionRig.session, "--bg", "fix the tests - now"]])
    }
}
