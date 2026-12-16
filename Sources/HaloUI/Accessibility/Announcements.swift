import AppKit
import HaloKit

/// What VoiceOver announces when the World changes: each request that starts pending.
public enum Announcements {
    /// "auth-statechart needs you. Wants to run a command in ~/code/lantern", for each request that is new.
    public static func new(from before: World, to after: World, looks: any AskLookSource) -> [String] {
        let pending = Asks.pending(after, looks)
        let waiting = Set(Asks.pending(before, looks).map(\.id))
        return pending.filter { !waiting.contains($0.id) }.map(text)
    }

    static func text(_ row: AskRow) -> String {
        "\(row.name) needs you. " + AskText.purpose(row.call, folder: row.folder)
    }

    /// Asks VoiceOver to read a line now, over what it reads.
    @MainActor public static func post(_ text: String, from element: Any) {
        NSAccessibility.post(element: element, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}
