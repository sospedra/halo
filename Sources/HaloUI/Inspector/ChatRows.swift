import Foundation
import HaloKit

/// What a transcript row is to the chat. A step is what the agent did between two messages: thinking, or a
/// tool call. The provider sends thinking as a tool row with no tool call.
public enum ChatRowKind: Sendable, Hashable {
    case person, reply, peer, tool, thinking

    public init(_ item: TranscriptItem) {
        switch item.role {
        case .user: self = .person
        case .assistant: self = .reply
        case .peer: self = .peer
        case .tool: self = item.tool == nil ? .thinking : .tool
        }
    }

    public var isStep: Bool { self == .tool || self == .thinking }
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
