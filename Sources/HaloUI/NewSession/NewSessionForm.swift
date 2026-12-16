import Foundation
import HaloKit

/// The folder a new session starts in when the person picks no other: the setting Folder for new sessions,
/// else the folder used last, which is the project of the newest session. The core reads the setting the same
/// way for a start that names no folder, so the sheet shows the folder the core would pick.
public enum NewSessionFolder {
    public static let setting = "sessions.folder"

    public static func suggested(in world: World) -> String? {
        if case .text(let folder)? = world.settings[setting], !folder.isEmpty { return folder }
        let sessions = world.nodes.values.filter { $0.kind == .session && $0.owner == nil }
        return sessions.max { ($0.since, $0.id.raw) < ($1.since, $1.id.raw) }?.project.raw
    }
}

/// The fields of the new session sheet (§ Chat and references, the row none yet: start).
public struct NewSessionForm: Sendable, Equatable {
    public var folder: String
    public var name: String
    public var prompt: String

    public init(folder: String = "", name: String = "", prompt: String = "") {
        self.folder = folder
        self.name = name
        self.prompt = prompt
    }

    /// An empty form in the suggested folder.
    public static func fresh(in world: World) -> NewSessionForm {
        NewSessionForm(folder: NewSessionFolder.suggested(in: world) ?? "")
    }

    /// The intent Start sends. Nil while the folder or the prompt is empty. With no name, the agent names the session.
    public var intent: Intent? {
        let body = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !folder.isEmpty, !body.isEmpty else { return nil }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return .start(ProjectID(folder), prompt: body, name: label.isEmpty ? nil : label)
    }
}

/// Where the last Start stands. A start the agent took closes the sheet and leaves it editing a new form.
public enum NewSessionStatus: Sendable, Equatable {
    case editing
    case starting
    case refused(String)
    case unsupported
}
