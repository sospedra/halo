import HaloKit
import HaloUI
import XCTest

/// R3: what the inspector card shows for each tool (§ Permissions, What the inspector card shows).
final class InspectorContentTests: XCTestCase {
    private func call(_ tool: String, _ verb: ToolVerb, _ summary: String, server: String? = nil, paths: [String] = []) -> ToolCall {
        ToolCall(id: ToolCallID("t1"), tool: tool, verb: verb, summary: summary, server: server, paths: paths)
    }

    func test_R3_bashShowsCommandFolderAndDescription() throws {
        let fields = try input(["command": "pnpm test --filter auth", "description": "Run the auth tests"])
        let content = AskContent.make(call("Bash", .run, "pnpm test --filter auth"), folder: "/Users/dev/code/lantern", input: fields)
        XCTAssertEqual(content, .command("pnpm test --filter auth", folder: "/Users/dev/code/lantern", description: "Run the auth tests"))
    }

    func test_R3_editShowsPathAndUnifiedDiff() throws {
        let fields = try input([
            "file_path": "/Users/dev/code/lantern/src/auth.ts",
            "old_string": "import a\nconst limit = 3\nexport { a }\n",
            "new_string": "import a\nconst limit = 5\nexport { a }\n",
        ])
        let content = AskContent.make(call("Edit", .write, "/Users/dev/code/lantern/src/auth.ts"), folder: nil, input: fields)
        guard case .diff(let path, let lines, _) = content else { return XCTFail("expected a diff, got \(content)") }
        XCTAssertEqual(path, "/Users/dev/code/lantern/src/auth.ts")
        XCTAssertEqual(lines.map(\.printed), [" import a", "-const limit = 3", "+const limit = 5", " export { a }"])
    }

    func test_R3_writeShowsEveryLineAdded() throws {
        let fields = try input(["file_path": "/tmp/p/notes.md", "content": "# Notes\n\nFirst line\n"])
        let content = AskContent.make(call("Write", .write, "/tmp/p/notes.md"), folder: nil, input: fields)
        guard case .diff(_, let lines, _) = content else { return XCTFail("expected a diff, got \(content)") }
        XCTAssertEqual(lines.map(\.printed), ["+# Notes", "+", "+First line"])
    }

    func test_R3_multiEditShowsEachEdit() throws {
        let fields = try input(["file_path": "/tmp/p/a.swift", "edits": [
            ["old_string": "let a = 1", "new_string": "let a = 2"],
            ["old_string": "let b = 1", "new_string": "let b = 3"],
        ]])
        guard case .diff(_, let lines, _) = AskContent.make(call("MultiEdit", .write, "/tmp/p/a.swift"), folder: nil, input: fields) else {
            return XCTFail("expected a diff")
        }
        XCTAssertEqual(lines.map(\.printed), ["-let a = 1", "+let a = 2", "-let b = 1", "+let b = 3"])
    }

    func test_R3_webFetchShowsDomainAndFullURL() throws {
        let url = "https://web.dev/articles/lcp?utm=1"
        let content = AskContent.make(call("WebFetch", .fetch, url), folder: nil, input: try input(["url": url, "prompt": "Read"]))
        XCTAssertEqual(content, .fetch(domain: "web.dev", url: url))
    }

    /// A tool server call shows server, tool and arguments, folded to one line until opened.
    func test_R3_serverCallShowsServerToolAndFoldedArguments() throws {
        let fields = try input(["table": "users", "limit": 5])
        let content = AskContent.make(call("mcp__supabase__delete_rows", .call, "users", server: "supabase"), folder: nil, input: fields)
        guard case .serverCall(let server, let tool, let arguments) = content else { return XCTFail("expected a server call") }
        XCTAssertEqual(server, "supabase")
        XCTAssertEqual(tool, "delete_rows")
        XCTAssertTrue(arguments.contains("\n"))
        XCTAssertEqual(AskContent.folded(arguments), #"{ "limit" : 5, "table" : "users" }"#)
    }

    /// The recorded Agent call of M0: the subagent type and the first lines of its prompt.
    func test_R3_agentShowsTypeAndFirstPromptLines() throws {
        let hook = try JSONSerialization.jsonObject(with: Data(contentsOf: Checkout.fixtures.appending(path: "0b/hooks/PreToolUse-Agent.json")))
        let fields = try input(try XCTUnwrap((hook as? [String: Any])?["tool_input"] as? [String: Any]))
        let content = AskContent.make(call("Agent", .spawn, "Run echo subagent probe"), folder: nil, input: fields)
        XCTAssertEqual(content, .agent(type: "general-purpose", prompt: ["Run the Bash command echo from-subagent, then reply ok."]))
        let long = try input(["prompt": (1...9).map { "line \($0)" }.joined(separator: "\n"), "subagent_type": "Explore"])
        XCTAssertEqual(AskContent.make(call("Agent", .spawn, "x"), folder: nil, input: long),
                       .agent(type: "Explore", prompt: ["line 1", "line 2", "line 3", "line 4"]))
    }

    func test_R3_otherToolShowsNameAndFormattedJSON() throws {
        let content = AskContent.make(call("NotebookRead", .other, "a.ipynb"), folder: nil, input: try input(["notebook_path": "a.ipynb"]))
        XCTAssertEqual(content, .other(tool: "NotebookRead", arguments: "{\n  \"notebook_path\" : \"a.ipynb\"\n}"))
    }

    /// The World carries no tool input yet. The card then shows what the call itself carries.
    func test_R3_withoutTheInputTheCardShowsTheCall() {
        XCTAssertEqual(AskContent.make(call("Bash", .run, "make test"), folder: "/tmp/p"), .command("make test", folder: "/tmp/p", description: nil))
        XCTAssertEqual(AskContent.make(call("Edit", .write, "a.swift", paths: ["/tmp/p/a.swift"]), folder: nil),
                       .diff(path: "/tmp/p/a.swift", lines: [], change: nil))
        XCTAssertEqual(AskContent.make(call("WebSearch", .fetch, "swift testing"), folder: nil), .other(tool: "WebSearch", arguments: "swift testing"))
    }

    func test_R3_diffKeepsThreeLinesOfContextAroundEachChange() {
        let old = (1...12).map { "line \($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "line 2\n", with: "line two\n").replacingOccurrences(of: "line 11", with: "line eleven")
        let printed = UnifiedDiff.lines(old: old, new: new).map(\.printed)
        XCTAssertEqual(printed, [
            " line 1", "-line 2", "+line two", " line 3", " line 4", " line 5",
            "@@", " line 8", " line 9", " line 10", "-line 11", "+line eleven", " line 12",
        ])
        XCTAssertEqual(UnifiedDiff.lines(old: "same", new: "same"), [])
    }
}
