import HaloKit
import SpriteKit

/// The color fields of the sky: a soft disc of radius 5.5R under each session, in its sky field color.
/// At most 24 draw, largest nodes first. They move with their nodes.
@MainActor final class FieldLayer: SKNode {
    private var fields: [NodeID: SKSpriteNode] = [:]

    func show(_ sessions: [(id: NodeID, radius: Double, tone: Tone)], store: TextureStore) {
        let chosen = sessions.sorted { $0.radius > $1.radius }.prefix(SkyMetrics.maxFields)
        let keep = Set(chosen.map(\.id))
        for (id, sprite) in fields where !keep.contains(id) {
            sprite.removeFromParent()
            fields[id] = nil
        }
        for field in chosen {
            guard let sized = store.field(radius: field.radius * SkyMetrics.fieldRadius) else { continue }
            let sprite = fields[field.id] ?? add(field.id)
            sprite.texture = sized.texture
            sprite.size = sized.size
            sprite.color = field.tone.nsColor
        }
    }

    private func add(_ id: NodeID) -> SKSpriteNode {
        let sprite = SKSpriteNode()
        sprite.colorBlendFactor = 1
        fields[id] = sprite
        addChild(sprite)
        return sprite
    }

    func place(_ positions: [NodeID: CGPoint]) {
        for (id, sprite) in fields {
            if let point = positions[id] { sprite.position = point }
        }
    }

    /// The field of each session with a sprite here.
    var ids: Dictionary<NodeID, SKSpriteNode>.Keys { fields.keys }

    var count: Int { fields.count }

    /// The fields of dimmed sessions draw at the project filter's share.
    func dim(_ dims: (NodeID) -> Bool) {
        for (id, sprite) in fields { sprite.alpha = dims(id) ? Metrics.filteredOpacity : 1 }
    }
}

/// The label above each project cluster: its name in capitals and, when all its sessions share one, the branch.
@MainActor final class ProjectLabelLayer: SKNode {
    struct Label: Equatable {
        let project: ProjectID
        let lines: [CaptionLine]
        let members: [NodeID]
    }

    private(set) var labels: [ProjectID: (label: Label, node: SKNode)] = [:]
    /// The space between the label and the top of its cluster.
    static let lift: CGFloat = 14
    /// The sharpness the labels drew at.
    private var sharpness: CGFloat = 1

    /// Shows these labels. A label draws again when its text changed, or when the zoom asks for other pixels.
    func show(_ next: [Label], store: TextureStore, sharpness wanted: CGFloat = 1) {
        let keep = Set(next.map(\.project))
        for (project, entry) in labels where !keep.contains(project) {
            entry.node.removeFromParent()
            labels[project] = nil
        }
        let resharpen = max(1, wanted) != max(1, sharpness)
        sharpness = wanted
        store.sharpness = wanted
        defer { store.sharpness = 1 }
        for label in next where resharpen || labels[label.project]?.label != label {
            labels[label.project]?.node.removeFromParent()
            let node = Self.render(label, store)
            addChild(node)
            labels[label.project] = (label, node)
        }
    }

    static func render(_ label: Label, _ store: TextureStore) -> SKNode {
        let node = SKNode()
        var bottom: CGFloat = 0
        for line in label.lines.reversed() {
            guard let sized = store.caption(line) else { continue }
            let sprite = SKSpriteNode(texture: sized.texture, size: sized.size)
            sprite.position = CGPoint(x: 0, y: bottom + sized.size.height / 2)
            node.addChild(sprite)
            bottom += sized.size.height
        }
        return node
    }

    /// Puts each label where `origin` has it, or above the bodies of its project's sessions.
    /// A label with no session on the graph, or with no place yet, hides.
    func place(_ body: (NodeID) -> CGRect?, origin: (ProjectID) -> CGPoint??, scale: CGFloat) {
        for (project, entry) in labels {
            let bodies = entry.label.members.compactMap(body)
            let spot = bodies.isEmpty ? nil : origin(project) ?? ClusterLabel.origin(over: bodies)
            entry.node.isHidden = spot == nil
            guard let spot else { continue }
            entry.node.position = spot
            entry.node.setScale(scale)
        }
    }

    /// Every label but the filtered project's draws at the filter's share. Nil shows all in full.
    func dim(except project: ProjectID?) {
        for (id, entry) in labels { entry.node.alpha = project == nil || id == project ? 1 : Metrics.filteredOpacity }
    }

    /// The frame of each label that shows, in the scene.
    func frames() -> [(project: ProjectID, frame: CGRect)] {
        labels.values.filter { !$0.node.isHidden }.map { ($0.label.project, $0.node.calculateAccumulatedFrame()) }
    }

    /// The labels of the sessions on the graph: one per project, with the project's sessions as members.
    static func labels(_ sessions: [Node]) -> [Label] {
        let byProject = Dictionary(grouping: sessions, by: \.project)
        return byProject.keys.sorted { $0.raw < $1.raw }.map { project in
            let members = (byProject[project] ?? []).map(\.id).sorted { $0.raw < $1.raw }
            return Label(project: project, lines: lines(project, byProject[project] ?? []), members: members)
        }
    }

    static func lines(_ project: ProjectID, _ sessions: [Node]) -> [CaptionLine] {
        let title = URL(filePath: project.raw).lastPathComponent.uppercased()
        var name = CaptionLine([TextRun(title, Tokens.Text.secondary)], .ui(TypeScale.caption, .semibold))
        name.tracking = TypeScale.projectTracking
        guard let shared = sharedBranch(sessions) else { return [name] }
        return [name, shared]
    }

    /// The branch line, when every session of the cluster is on one branch.
    static func sharedBranch(_ sessions: [Node]) -> CaptionLine? {
        let branches = Set(sessions.map(\.facts.branch))
        guard branches.count == 1, let first = sessions.first, first.facts.branch != nil else { return nil }
        return Captions.branch(first.facts)
    }
}
