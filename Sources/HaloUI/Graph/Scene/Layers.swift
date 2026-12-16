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

    var count: Int { fields.count }
}

/// The label above each project cluster: its name in capitals and, when all its sessions share one, the branch.
@MainActor final class ProjectLabelLayer: SKNode {
    struct Label: Equatable {
        let project: ProjectID
        let lines: [CaptionLine]
        let members: [NodeID]
    }

    private var labels: [ProjectID: (label: Label, node: SKNode)] = [:]
    /// The space between the label and the top of its cluster.
    static let lift: CGFloat = 14

    func show(_ next: [Label], store: TextureStore) {
        let keep = Set(next.map(\.project))
        for (project, entry) in labels where !keep.contains(project) {
            entry.node.removeFromParent()
            labels[project] = nil
        }
        for label in next where labels[label.project]?.label != label {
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

    /// Puts each label above the top of its cluster's nodes.
    func place(_ bounds: [NodeID: CGRect], scale: CGFloat) {
        for (_, entry) in labels {
            let boxes = entry.label.members.compactMap { bounds[$0] }
            guard let first = boxes.first else { continue }
            let box = boxes.dropFirst().reduce(first) { $0.union($1) }
            entry.node.position = CGPoint(x: box.midX, y: box.maxY + Self.lift)
            entry.node.setScale(scale)
        }
    }

    /// The labels of a World: one per project with a session.
    static func labels(_ world: World, sessions: [Node]) -> [Label] {
        let byProject = Dictionary(grouping: sessions, by: \.project)
        return byProject.keys.sorted { $0.raw < $1.raw }.map { project in
            let members = world.nodes.values.filter { $0.project == project }.map(\.id)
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
