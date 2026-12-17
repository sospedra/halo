import HaloKit
import SpriteKit

/// What one pass changed, for the parts that follow the node drawings.
struct PassResult {
    /// Nodes whose drawing differs.
    var changed = Set<NodeID>()
    /// Nodes whose lines or links may differ: they came, went, or changed their tones, their size or their work.
    var relinked = Set<NodeID>()
    /// A session's field may differ.
    var fields = false
}

extension GraphScene {
    /// One pass: draws again the nodes and lines that wait, and tells the layout what differs.
    /// Every patch since the last pass counts in it, so patches within one frame cost one pass.
    /// A frame gives the pass a time: nodes that may draw in turns and do not fit it wait for the next frame.
    /// True when a drawing changed.
    @discardableResult
    func flush(within budget: Duration? = nil) -> Bool {
        guard !debt.isEmpty else { return false }
        let due = debt
        debt = SceneDebt()
        catchingUp = due.unseen
        defer { catchingUp = false }
        work.passes += 1
        var context = context()
        var ids = due.everything ? Set(world.nodes.keys).union(drawings.keys) : due.nodes
        if ids.isSuperset(of: index.agents) { clockDrawn = context.now }
        let relabelled = relabel(&ids) || due.everything
        context.labelledBranches = book.branched
        let deadline = due.drawsInTurns ? budget.map { ContinuousClock.now + $0 } : nil
        let result = draw(inOrder(ids, turns: deadline != nil), &context, until: deadline)
        let edges = lines(of: due, with: result)
        for id in edges { syncLine(id, context, before: due.before[id]) }
        let drawn = due.everything ? Set(sprites.keys) : result.changed
        syncLayers(fields: result.fields || due.everything, labels: relabelled)
        dim(drawn, everything: due.everything)
        detail(drawn, lines: edges)
        syncLayout(nodes: due.everything ? ids : result.changed, edges: edges, labels: relabelled)
        boundsChanged = boundsChanged || !result.changed.isEmpty
        return !result.changed.isEmpty
    }

    /// The lines of a pass: the ones that wait, and every line of a node that came, went or changed its look.
    private func lines(of due: SceneDebt, with result: PassResult) -> Set<EdgeID> {
        guard !due.everything else { return Set(world.edges.keys).union(lines.keys) }
        return result.relinked.reduce(into: due.edges) { edges, id in edges.formUnion(index.lines[id] ?? []) }
    }

    private func syncLayers(fields: Bool, labels: Bool) {
        if fields { syncFields() }
        if labels { syncLabels() }
    }

    // MARK: - Labels

    /// A session or teammate with no owner sits under its project's label while it is on the graph.
    private func seat(of node: Node?, _ context: DrawingContext) -> ProjectID? {
        guard let node, node.kind == .session || node.kind == .teammate, node.owner == nil else { return nil }
        let look = looks.look(of: node)
        return look == .gone || context.hides(node, look) ? nil : node.project
    }

    /// Seats the sessions among `ids` and builds the labels of their projects again. When a label gains or loses
    /// its branch line, the sessions under it join `ids`, since they show or hide their own. True when a label changed.
    private func relabel(_ ids: inout Set<NodeID>) -> Bool {
        let context = context()
        var touched = Set<ProjectID>()
        for id in ids {
            let next = seat(of: world.nodes[id], context)
            let old = book.seat(of: id)
            guard next != nil || old != nil else { continue }
            touched.formUnion([old, next].compactMap { $0 })
            book.seat(id, in: next)
        }
        let before = book.branched
        var changed = false
        for project in touched { changed = book.rebuild(project, world) || changed }
        for project in before.symmetricDifference(book.branched) { ids.formUnion(book.labels[project]?.members ?? []) }
        return changed
    }

    // MARK: - Nodes

    /// The nodes of a pass, last first. A pass in turns ends with the nodes nearest the middle of the window,
    /// so those draw first.
    private func inOrder(_ ids: Set<NodeID>, turns: Bool) -> [NodeID] {
        guard turns else { return Array(ids) }
        let center = rig.pose.center
        let distance = { [positions] (id: NodeID) -> CGFloat in
            positions[id].map { hypot($0.x - center.x, $0.y - center.y) } ?? .infinity
        }
        return ids.sorted { distance($0) > distance($1) }
    }

    /// Makes the drawing of each node again. A session that comes or goes takes all it owns with it.
    /// Past the deadline, the nodes left wait for the next pass.
    private func draw(_ ids: [NodeID], _ context: inout DrawingContext, until deadline: ContinuousClock.Instant?) -> PassResult {
        var result = PassResult()
        var seen = Set(ids)
        var queue = ids
        while let id = queue.popLast() {
            if draw(id, &context, &result) {
                for owned in index.family(of: id) where seen.insert(owned).inserted { queue.append(owned) }
            }
            guard let deadline, ContinuousClock.now >= deadline else { continue }
            debt.nodes.formUnion(queue)
            debt.inTurns = true
            break
        }
        return result
    }

    /// Marks every node to draw again, a few per frame, as after a zoom past a caption mark.
    func redrawInTurns() {
        debt.nodes.formUnion(drawings.keys)
        debt.inTurns = true
        open()
    }

    /// Draws one node. True when it came to the graph or left it.
    private func draw(_ id: NodeID, _ context: inout DrawingContext, _ result: inout PassResult) -> Bool {
        let old = drawings[id]
        guard let node = world.nodes[id] else {
            forget(id, &result)
            return old.map { !$0.isGone } ?? false
        }
        if index.agents.contains(id) { context.activity[id] = activity.bars(id, now: context.now) }
        let next = NodeDrawing.make(node, looks.look(of: node), in: context)
        work.drawings += 1
        guard next != old else { return false }
        drawings[id] = next
        result.changed.insert(id)
        if Self.linkKey(old) != Self.linkKey(next) { result.relinked.insert(id) }
        if index.agents.contains(id), Self.fieldKey(old) != Self.fieldKey(next) { result.fields = true }
        show(id, next, appearing: old == nil)
        return (old?.isGone ?? true) != next.isGone
    }

    /// A node that left the World: its sprite fades, and the scene keeps nothing of it.
    private func forget(_ id: NodeID, _ result: inout PassResult) {
        guard drawings.removeValue(forKey: id) != nil else { return }
        positions[id] = nil
        result.changed.insert(id)
        result.relinked.insert(id)
        result.fields = result.fields || fields.ids.contains(id)
        if let sprite = sprites[id] { leave(id, sprite) }
    }

    private func show(_ id: NodeID, _ drawing: NodeDrawing, appearing: Bool) {
        guard !drawing.isGone else {
            if let sprite = sprites[id] { leave(id, sprite) }
            return
        }
        let sprite = sprites[id] ?? add(id, appearing: appearing)
        sprite.show(drawing, store: store)
        sprite.zPosition = hovered == id || focused == id ? Self.attendedDepth : 0
        animating[id] = drawing.animates && !sprite.isTiny ? sprite : nil
    }

    /// A node with the pointer or the focus draws over its neighbours, so its whole text reads.
    static let attendedDepth: CGFloat = 20

    /// What the lines and links of a node read from its drawing.
    private static func linkKey(_ drawing: NodeDrawing?) -> [AnyHashable?] {
        guard let drawing, !drawing.isGone else { return [] }
        return [drawing.tones, drawing.radius, drawing.shape, drawing.dot == .working]
    }

    /// What the color field of a session reads from its drawing.
    private static func fieldKey(_ drawing: NodeDrawing?) -> [AnyHashable?] {
        guard let drawing, !drawing.isGone else { return [] }
        return [drawing.tones?.skyField, drawing.radius, drawing.shape]
    }

    // MARK: - Time

    /// Draws again what reads the clock: the sessions, with their time in state and their bars.
    /// True when a caption turned over.
    func refresh() -> Bool {
        debt.nodes.formUnion(index.agents)
        return flush()
    }
}
