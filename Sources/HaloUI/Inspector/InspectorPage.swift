import Foundation
import HaloKit

/// The tabs of § Screens › Inspector.
public enum InspectorTab: String, CaseIterable, Sendable, Hashable {
    case chat, transcript, activity, files, processes, usage, overview, tools, calls, preview, changes

    public var title: String {
        switch self {
        case .chat: "Chat"
        case .transcript: "Transcript"
        case .activity: "Activity"
        case .files: "Files"
        case .processes: "Processes"
        case .usage: "Usage"
        case .overview: "Overview"
        case .tools: "Tools"
        case .calls: "Calls"
        case .preview: "Preview"
        case .changes: "Changes"
        }
    }

    /// The tabs of each kind. An artifact also has an Activity tab.
    public static func tabs(for kind: NodeKind) -> [InspectorTab] {
        switch kind {
        case .session, .teammate: [.chat, .activity, .files, .processes, .usage]
        case .subagent: [.transcript, .activity]
        case .process: [.overview, .activity]
        case .connection: [.tools, .calls]
        case .artifact: [.preview, .changes, .activity]
        }
    }
}

/// One step of the breadcrumb: project, owner, node. A step with a node opens it.
public struct Crumb: Sendable, Hashable {
    public let title: String
    public let node: NodeID?
}

/// One reading of the summary strip. A reading with a meter draws as a bar.
public struct SummaryItem: Sendable, Hashable {
    public let label: String
    public let value: String
    public var mono = false
    public var meter: Double?
}

/// One chip of the Used by row: a node that owns or uses this one.
public struct UsedByChip: Sendable, Hashable {
    public let node: NodeID
    public let title: String
}

/// What a footer button does.
public enum InspectorAction: Sendable, Hashable {
    case revealInFinder(String)
    case referenceInChat(NodeID)
    case open(String)
    case openURL(URL)
    case focusTerminal(NodeID)
    case reply(NodeID)
    case resume(NodeID)
    case inspect(NodeID)

    /// The command whose key does the same, for the button's tooltip.
    public var command: KeyCommand? {
        switch self {
        case .reply: .reply
        case .referenceInChat: .reference
        case .focusTerminal: .interrupt
        default: nil
        }
    }

    public var title: String {
        switch self {
        case .revealInFinder: "Reveal in Finder"
        case .referenceInChat: "Reference in chat"
        case .open: "Open"
        case .openURL(let url): "Open \(url.host() ?? "")" + (url.port.map { ":\($0)" } ?? "")
        case .focusTerminal: "Focus terminal"
        case .reply: "Reply"
        case .resume: "Resume"
        case .inspect: "Open owner"
        }
    }
}

/// A key hint of the footer. Its key comes from the KeyMap, as the person set it.
public struct KeyHint: Sendable, Hashable {
    public let command: KeyCommand
    public let title: String

    public func key(in keyMap: KeyMap) -> String { keyMap.label(command) }

    public static let footer = [
        KeyHint(command: .quickLook, title: "Quick Look"), KeyHint(command: .open, title: "Open"),
        KeyHint(command: .reference, title: "Reference"), KeyHint(command: .close, title: "Close"),
    ]
}

/// Everything the panel shows for one node, built from the World by pure functions.
public struct InspectorPage: Sendable, Hashable {
    public let node: NodeID
    public let kind: NodeKind
    public let look: NodeLook
    public let crumbs: [Crumb]
    public let name: String
    public let status: String
    public let summary: [SummaryItem]
    public let tabs: [InspectorTab]
    public let usedBy: [UsedByChip]
    public let actions: [InspectorAction]
    public let primary: InspectorAction?
    /// A short reading beside a tab title, such as the lines an artifact's writes changed beside Changes.
    public let badges: [InspectorTab: String]

    /// Whether the node takes messages from the composer.
    public var hasComposer: Bool { tabs.contains(.chat) }
}

extension InspectorPage {
    /// The page of a node, or nil when the World does not hold it.
    /// `fileSize` reads the size of an artifact, so tests run without the file system.
    public static func build(
        _ id: NodeID, in world: World, fileSize: (String) -> Int? = PageText.fileSize
    ) -> InspectorPage? {
        guard let node = world.nodes[id] else { return nil }
        let look = ChartLooks().look(of: node)
        let actions = PageActions.actions(node, look, world)
        return InspectorPage(
            node: id, kind: node.kind, look: look, crumbs: crumbs(node, world), name: node.name,
            status: PageText.status(node, look, world, fileSize: fileSize),
            summary: PageSummary.items(node, look, world, fileSize: fileSize),
            tabs: InspectorTab.tabs(for: node.kind), usedBy: usedBy(node, world),
            actions: actions, primary: PageActions.primary(node, actions),
            badges: node.kind == .artifact ? node.facts.lines.map { [.changes: PageText.lines($0)] } ?? [:] : [:]
        )
    }

    static func crumbs(_ node: Node, _ world: World) -> [Crumb] {
        let project = Crumb(title: PageText.projectName(node.project), node: nil)
        let owner = node.owner.flatMap { world.nodes[$0] }.map { Crumb(title: $0.name, node: $0.id) }
        return [project] + (owner.map { [$0] } ?? []) + [Crumb(title: node.name, node: node.id)]
    }

    /// One chip per node that owns or uses this one, writers first, then the most recent.
    static func usedBy(_ node: Node, _ world: World) -> [UsedByChip] {
        let edges = world.edges.values.filter { $0.to == node.id && ($0.kind == .owns || $0.kind == .uses) }
            .sorted { ($0.kind == .owns ? 0 : 1, $1.last) < ($1.kind == .owns ? 0 : 1, $0.last) }
        var chips = edges.compactMap { edge in
            world.nodes[edge.from].map { UsedByChip(node: $0.id, title: chipTitle($0, edge, node.kind, world.at)) }
        }
        if let owner = node.owner, !chips.contains(where: { $0.node == owner }), let ownerNode = world.nodes[owner] {
            chips.insert(UsedByChip(node: owner, title: ownerNode.name + PageText.separator + "owns"), at: 0)
        }
        return chips
    }

    static func chipTitle(_ user: Node, _ edge: Edge, _ kind: NodeKind, _ now: Date) -> String {
        let verb: String
        switch (edge.kind, kind) {
        case (.owns, .artifact): verb = "wrote"
        case (_, .artifact): verb = "read " + PageText.ago(edge.last, now)
        case (.owns, _): verb = "owns"
        default: verb = "uses " + PageText.ago(edge.last, now)
        }
        return user.name + PageText.separator + verb
    }
}

/// The up to three footer actions of each kind. Interrupt is not offered (decision 9.3).
enum PageActions {
    static func actions(_ node: Node, _ look: NodeLook, _ world: World) -> [InspectorAction] {
        switch node.kind {
        case .session, .teammate:
            let answer: InspectorAction = look == .dormant ? .resume(node.id) : .reply(node.id)
            return [.focusTerminal(node.id), answer]
        case .subagent:
            return node.owner.map { [.inspect($0)] } ?? []
        case .process:
            return processActions(node)
        case .connection:
            return []
        case .artifact:
            guard let path = node.facts.path else { return [.referenceInChat(node.id)] }
            return [.revealInFinder(path), .referenceInChat(node.id), .open(path)]
        }
    }

    static func processActions(_ node: Node) -> [InspectorAction] {
        let folder = node.facts.folder.map { [InspectorAction.revealInFinder($0)] } ?? []
        let port = node.facts.ports.first.flatMap { URL(string: "http://localhost:\($0)") }.map { [InspectorAction.openURL($0)] } ?? []
        let terminal = node.owner.map { [InspectorAction.focusTerminal($0)] } ?? []
        return Array((folder + port + terminal).prefix(3))
    }

    /// The filled button: Open for an artifact, Reply or Resume for a session.
    static func primary(_ node: Node, _ actions: [InspectorAction]) -> InspectorAction? {
        actions.last { action in
            switch action {
            case .open, .reply, .resume, .openURL: true
            default: false
            }
        }
    }
}

/// The readings of the summary strip for each kind. A reading with no value is left out.
enum PageSummary {
    static func items(_ node: Node, _ look: NodeLook, _ world: World, fileSize: (String) -> Int?) -> [SummaryItem] {
        switch node.kind {
        case .session, .teammate: session(node.facts)
        case .subagent: subagent(node, world)
        case .process: process(node)
        case .connection: connection(node, look, world)
        case .artifact: artifact(node, world, fileSize: fileSize)
        }
    }

    static func session(_ facts: Facts) -> [SummaryItem] {
        var items: [SummaryItem?] = [
            facts.model.map { SummaryItem(label: "Model", value: $0) },
            facts.folder.map { SummaryItem(label: "Folder", value: PageText.home($0), mono: true) },
            facts.branch.map { SummaryItem(label: "Branch", value: PageText.branch($0, facts.review), mono: true) },
            context(facts),
        ]
        if let tasks = facts.tasks, tasks.total > 0 {
            items.append(SummaryItem(label: "Tasks", value: "\(tasks.done)/\(tasks.total)", mono: true))
        }
        items.append(facts.lines.map { SummaryItem(label: "Lines", value: PageText.lines($0), mono: true) })
        items.append(facts.cost.map { SummaryItem(label: "Cost", value: Captions.money($0), mono: true) })
        return items.compactMap { $0 }
    }

    static func subagent(_ node: Node, _ world: World) -> [SummaryItem] {
        let owner = node.owner.flatMap { world.nodes[$0]?.name }
        return [
            SummaryItem(label: "Type", value: node.hints.title ?? "subagent"),
            owner.map { SummaryItem(label: "Owner", value: $0) },
            context(node.facts),
            node.facts.tokens.map { SummaryItem(label: "Tokens", value: PageText.count($0.input + $0.output), mono: true) },
        ].compactMap { $0 }
    }

    static func process(_ node: Node) -> [SummaryItem] {
        let facts = node.facts
        return [
            SummaryItem(label: "Command", value: node.name, mono: true),
            facts.folder.map { SummaryItem(label: "Folder", value: PageText.home($0), mono: true) },
            facts.pid.map { SummaryItem(label: "PID", value: "\($0)", mono: true) },
            facts.ports.isEmpty ? nil : SummaryItem(label: "Ports", value: facts.ports.map(String.init).joined(separator: ", "), mono: true),
            SummaryItem(label: "Since", value: PageText.clock(node.since)),
            facts.exit.map { SummaryItem(label: "Exit", value: "\($0)", mono: true) },
        ].compactMap { $0 }
    }

    static func connection(_ node: Node, _ look: NodeLook, _ world: World) -> [SummaryItem] {
        let callers = Set(world.edges.values.filter { $0.to == node.id && $0.kind == .uses }.map(\.from)).count
        return [
            SummaryItem(label: "Server", value: node.name, mono: true),
            SummaryItem(label: "Callers", value: "\(callers)", mono: true),
            SummaryItem(label: "Calls", value: "\(node.facts.calls)", mono: true),
            SummaryItem(label: "Failures", value: look == .failing ? "failing" : "none"),
        ]
    }

    static func artifact(_ node: Node, _ world: World, fileSize: (String) -> Int?) -> [SummaryItem] {
        let path = node.facts.path ?? node.name
        let edges = world.edges.values.filter { $0.to == node.id }
        let names = { (kind: EdgeKind) in
            Set(edges.filter { $0.kind == kind }.compactMap { world.nodes[$0.from]?.name }).sorted().joined(separator: ", ")
        }
        let writers = names(.owns).isEmpty ? node.owner.flatMap { world.nodes[$0]?.name } ?? "" : names(.owns)
        return [
            SummaryItem(label: "Path", value: PageText.home(path), mono: true),
            SummaryItem(label: "Type", value: PageText.fileType(path)),
            fileSize(path).map { SummaryItem(label: "Size", value: PageText.bytes($0), mono: true) },
            writers.isEmpty ? nil : SummaryItem(label: "Writers", value: writers),
            names(.uses).isEmpty ? nil : SummaryItem(label: "Readers", value: names(.uses)),
        ].compactMap { $0 }
    }

    static func context(_ facts: Facts) -> SummaryItem? {
        facts.context.map { SummaryItem(label: "Context", value: "\(Int(($0 * 100).rounded()))%", mono: true, meter: $0) }
    }
}

/// The words and numbers of the page.
public enum PageText {
    static let separator = Captions.separator

    /// The status line: the state with the time in state, or for an artifact its type, size and last writer.
    static func status(_ node: Node, _ look: NodeLook, _ world: World, fileSize: (String) -> Int?) -> String {
        switch node.kind {
        case .session, .subagent, .teammate:
            return Captions.stateRun(node, look, world.at).text
        case .artifact:
            return artifactStatus(node, world, fileSize: fileSize)
        case .process, .connection:
            return Captions.timed(label(look, node), node, world.at)
        }
    }

    static func artifactStatus(_ node: Node, _ world: World, fileSize: (String) -> Int?) -> String {
        let path = node.facts.path ?? node.name
        let writer = world.edges.values.filter { $0.to == node.id && $0.kind == .owns }.max { $0.last < $1.last }
        let author = (writer?.from ?? node.owner).flatMap { world.nodes[$0]?.name }
        let written = author.map { "written by \($0) " + ago(writer?.last ?? node.since, world.at) }
        return [fileType(path), fileSize(path).map(bytes), written].compactMap { $0 }.joined(separator: separator)
    }

    static func label(_ look: NodeLook, _ node: Node) -> String {
        switch look {
        case .running: "Running"
        case .listening: "Listening on " + node.facts.ports.map(String.init).joined(separator: ", ")
        case .exitedOK: "Exited"
        case .exitedFailed: "Failed with status \(node.facts.exit ?? 1)"
        case .ready: "Ready"
        case .calling: "Calling"
        case .failing: "Failing"
        case .missing: "Missing"
        default: "Idle"
        }
    }

    public static func projectName(_ project: ProjectID) -> String {
        let last = URL(filePath: project.raw).lastPathComponent
        return last.isEmpty ? project.raw : last.lowercased()
    }

    static func ago(_ date: Date, _ now: Date) -> String {
        Captions.duration(now.timeIntervalSince(date)) + " ago"
    }

    static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func branch(_ branch: String, _ review: Review?) -> String {
        guard let review else { return branch }
        let checks: String
        switch review.checks {
        case .passed: checks = " ✓"
        case .failed: checks = " ✗"
        case .pending: checks = " …"
        case .none: checks = ""
        }
        return branch + separator + "PR #\(review.number)" + checks
    }

    static func lines(_ lines: LineChange) -> String {
        "+\(lines.added) \(Captions.minus)\(lines.removed)"
    }

    static func count(_ value: Int) -> String {
        value >= 1_000_000 ? String(format: "%.1fM", Double(value) / 1_000_000)
            : value >= 1_000 ? String(format: "%.1fk", Double(value) / 1_000) : "\(value)"
    }

    static func bytes(_ size: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    /// A path under the home folder starts with ~.
    static func home(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static func fileType(_ path: String) -> String {
        let types = ["md": "Markdown", "swift": "Swift", "json": "JSON", "ts": "TypeScript", "tsx": "TypeScript",
                     "js": "JavaScript", "py": "Python", "rs": "Rust", "go": "Go", "html": "HTML", "css": "CSS",
                     "yml": "YAML", "yaml": "YAML", "sh": "Shell", "txt": "Text"]
        let ext = URL(filePath: path).pathExtension.lowercased()
        return types[ext] ?? (ext.isEmpty ? "File" : ext.uppercased())
    }

    /// The size of a file on disk, or nil when it is gone.
    public static func fileSize(_ path: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue
    }
}
