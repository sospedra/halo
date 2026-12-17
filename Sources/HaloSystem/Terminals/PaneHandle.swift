import Foundation
import HaloKit

/// What a command line bridge needs to find its pane again. It travels as the text of `TerminalRef.handle`.
struct PaneHandle: Codable, Equatable, Sendable {
    var pane: String
    /// The path of the terminal's own command line tool. Nil when the session does not name it.
    var tool: String?
    /// The server or the socket the pane lives on.
    var server: String?
    /// The bundle identifier of the app to bring to the front.
    var app: String?

    /// The same handle always gives the same text, so a reference that did not change compares equal.
    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? pane
    }

    /// Nil for a reference that another bridge found.
    init?(_ ref: TerminalRef, bridge: String) {
        guard ref.bridge == bridge, let text = ref.handle else { return nil }
        guard let handle = try? JSONDecoder().decode(PaneHandle.self, from: Data(text.utf8)) else { return nil }
        self = handle
    }

    init(pane: String, tool: String?, server: String?, app: String?) {
        self.pane = pane
        self.tool = tool
        self.server = server
        self.app = app
    }
}

/// One call of a terminal's command line tool: the executable and its arguments. Never through a shell.
struct TerminalCommand: Equatable, Sendable {
    static let env = URL(filePath: "/usr/bin/env")

    var executable: URL
    var arguments: [String]

    /// The tool at its path. With no path, /usr/bin/env finds it by name.
    init(tool: String?, named name: String, _ arguments: [String]) {
        executable = tool.map { URL(filePath: $0) } ?? Self.env
        self.arguments = (tool == nil ? [name] : []) + arguments
    }

    /// The same call with one more variable in its environment.
    func with(_ variable: String, _ value: String?) -> TerminalCommand {
        guard let value else { return self }
        var call = self
        call.arguments = ["\(variable)=\(value)"] + (executable == Self.env ? [] : [executable.path]) + arguments
        call.executable = Self.env
        return call
    }
}

extension CommandRunner {
    /// True when the tool ran and exited with 0.
    func succeeds(_ call: TerminalCommand) async -> Bool {
        await run(call.executable, call.arguments, in: nil)?.status == 0
    }
}
