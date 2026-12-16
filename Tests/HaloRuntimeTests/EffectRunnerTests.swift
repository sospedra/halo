import Foundation
import HaloKit
import HaloRuntime
import XCTest

final class EffectRunnerTests: RuntimeTestCase {
    private let node = NodeID("claude-code/session/a")
    private let wake = TimerID(chart: "session", instance: "claude-code/session/a", name: "wake")

    func test_aCommandRunsOnItsProviderAndTheAnswerReturnsAsAnEvent() async throws {
        let journal = try journal()
        let provider = FakeProvider("fake", answer: .held)
        var parts = parts(journal, reduce: scripted { [node] in
            $0.id.raw == "ask" ? [.command(ProviderID("fake"), .deliver(node, text: "hello"))] : []
        })
        parts.providers = ProviderRegistry([provider])
        let runtime = try await started(parts)
        var patches = runtime.patches().makeAsyncIterator()

        await runtime.feed(event("ask"))
        let answered = await patches.applied { $0.hasPrefix("halo/commandEnded/") }
        let commands = await provider.commands.next()
        XCTAssertEqual(commands, [.deliver(node, text: "hello")])
        await runtime.flush()
        let answer = try await stored(journal).last
        XCTAssertEqual(answer?.id.raw, answered)
        XCTAssertEqual(answer?.kind, .commandEnded(.deliver(node, text: "hello"), .held))
        XCTAssertEqual(answer?.subject, node)
        XCTAssertEqual(answer?.provider, ProviderID("halo"))
    }

    func test_aCommandToAnUnknownProviderEndsUnsupported() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal, reduce: scripted { [node] in
            $0.id.raw == "ask" ? [.command(ProviderID("gone"), .interrupt(node))] : []
        }))
        var patches = runtime.patches().makeAsyncIterator()

        await runtime.feed(event("ask"))
        _ = await patches.applied { $0.hasPrefix("halo/commandEnded/") }
        await runtime.flush()
        let answer = try await stored(journal).last
        XCTAssertEqual(answer?.kind, .commandEnded(.interrupt(node), .unsupported))
    }

    func test_aStartedTimerReturnsAsATimerEventAboutItsInstance() async throws {
        let journal = try journal()
        let runtime = try await started(parts(journal, reduce: scripted { [wake] in
            $0.id.raw == "arm" ? [.startTimer(wake, .seconds(60))] : []
        }))
        var patches = runtime.patches().makeAsyncIterator()

        await runtime.feed(event("arm"))
        XCTAssertEqual(scheduler.pending, [wake: day0.addingTimeInterval(60)])
        scheduler.advance(by: 60)
        _ = await patches.applied { $0.hasPrefix("halo/timer/") }
        await runtime.flush()
        let fired = try await stored(journal).last
        XCTAssertEqual(fired?.kind, .timer(wake))
        XCTAssertEqual(fired?.subject, node)
        XCTAssertEqual(fired?.at, day0.addingTimeInterval(60))
    }

    func test_aCancelledTimerLeavesTheScheduler() async throws {
        let runtime = try await started(parts(try journal(), reduce: scripted { [wake] in
            switch $0.id.raw {
            case "arm": [.startTimer(wake, .seconds(60))]
            case "disarm": [.cancelTimer(wake)]
            default: []
            }
        }))

        await runtime.feed(event("arm"))
        await runtime.feed(event("disarm"))
        XCTAssertEqual(scheduler.pending, [:])
    }

    func test_noticesReachTheNotifierInTheirOrder() async throws {
        let notifier = RecordingNotifier()
        let notice = Notice(id: NoticeID("n1"), kind: .needsYou, title: "halo-core", body: "Bash: rm -rf build")
        var parts = parts(try journal(), reduce: scripted {
            $0.id.raw == "ask" ? [.notify(notice), .retract(notice.id)] : []
        })
        parts.notifier = notifier
        let runtime = try await started(parts)

        await runtime.feed(event("ask"))
        let log = await notifier.log.next(2)
        XCTAssertEqual(log, ["post n1", "retract n1"])
    }

    func test_focusReachesTheBridgeTheRefNames() async throws {
        let apple = RecordingTerminal(id: "apple-terminal")
        let iterm = RecordingTerminal(id: "iterm2")
        let tab = TerminalRef(bridge: "iterm2", tty: "/dev/ttys004", handle: "w1t2")
        var parts = parts(try journal(), reduce: scripted { $0.id.raw == "focus" ? [.focus(tab)] : [] })
        parts.terminals = [apple, iterm]
        let runtime = try await started(parts)

        await runtime.feed(event("focus"))
        let focused = await iterm.focused.next()
        XCTAssertEqual(focused, [tab])
        XCTAssertEqual(apple.focused.all, [])
    }

    func test_registryNamesTheOwnerOfAProcessFromTheProviderThatKnowsIt() {
        var stranger = FakeProvider("one")
        stranger.owns = 7
        var owner = FakeProvider("two")
        owner.owns = 42
        let registry = ProviderRegistry([stranger, owner])

        XCTAssertEqual(registry.owner(of: ProcessSighting(pid: 42, command: "node", change: .new)), NodeID("two/session/owner"))
        XCTAssertNil(registry.owner(of: ProcessSighting(pid: 9, command: "node", change: .new)))
        XCTAssertEqual(registry[ProviderID("two")]?.displayName, "Fake two")
    }
}
