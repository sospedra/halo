import Foundation
import HaloKit

/// The words of the permission cards.
public enum AskText {
    public static let needsYou = "Needs you"
    public static let elsewhere = "Answered in the terminal"
    public static let waitsInTerminal = "It waits for your answer in its terminal."
    public static let focusTerminal = "Focus terminal"
    public static let risky = "Risky"
    public static let denyMessage = "Message for Claude"

    /// "Needs you · 2m", counted from when the request arrived.
    public static func waiting(since: Date, now: Date) -> String {
        needsYou + Captions.separator + Captions.duration(now.timeIntervalSince(since))
    }

    /// The exact time, for the accessibility value of a relative time.
    public static func exact(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .standard)
    }

    /// What the agent wants, in one line: "Wants to run a command in ~/code/lantern".
    public static func purpose(_ call: ToolCall, folder: String?) -> String {
        let place = folder.map { " in " + home($0) } ?? ""
        switch call.verb {
        case .run: return "Wants to run a command" + place
        case .write: return "Wants to change a file"
        case .read: return "Wants to read a file"
        case .search: return "Wants to search" + place
        case .fetch: return "Wants to fetch a page"
        case .spawn: return "Wants to start a subagent"
        case .message: return "Wants to send a message"
        case .call: return "Wants to call " + (call.server ?? call.tool)
        case .other: return "Wants to use " + call.tool
        }
    }

    /// The title of a question or plan card: the agent's own tool name, shown as is.
    public static func waitTitle(_ call: ToolCall?) -> String {
        call.map { "Waiting on " + $0.tool } ?? "Waiting for you"
    }

    /// A path under the home folder starts with ~.
    public static func home(_ path: String) -> String {
        let home = NSHomeDirectory()
        guard path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    /// The SF Symbol of a tool verb.
    public static func symbol(_ verb: ToolVerb) -> String {
        switch verb {
        case .run: "terminal"
        case .write: "pencil"
        case .read: "doc.text"
        case .search: "magnifyingglass"
        case .fetch: "globe"
        case .spawn: "person.2"
        case .message: "bubble.left"
        case .call: "puzzlepiece.extension"
        case .other: "wrench.and.screwdriver"
        }
    }
}
