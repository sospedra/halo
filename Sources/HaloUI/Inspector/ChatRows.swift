import Foundation
import HaloKit

/// What a transcript row is to the chat. A step is what happened between two messages: thinking, a tool
/// call, or a note. A note is a line the agent's program wrote for itself, such as a slash command: the
/// provider sends it as a tool row with no tool call.
public enum ChatRowKind: Sendable, Hashable {
    case person, reply, peer, tool, thinking, note

    public init(_ item: TranscriptItem) {
        switch item.role {
        case .user: self = .person
        case .assistant: self = .reply
        case .peer: self = .peer
        case .thinking: self = .thinking
        case .tool: self = item.tool == nil ? .note : .tool
        }
    }

    public var isStep: Bool { Self.steps.contains(self) }

    /// A tool call and a note draw on one line.
    var isOneLine: Bool { self == .tool || self == .note }

    static let steps: Set<ChatRowKind> = [.tool, .thinking, .note]
}

/// Which rows the Chat and Transcript tabs draw.
public enum ChatRows {
    /// Every step when steps show, else none. A message with no words draws nothing.
    public static func shown(_ items: [TranscriptItem], steps: Bool) -> [TranscriptItem] {
        items.filter { ChatRowKind($0).isStep ? steps : hasWords($0) }
    }

    private static func hasWords(_ item: TranscriptItem) -> Bool {
        item.text.contains { !$0.isWhitespace }
    }
}
