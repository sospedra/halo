import Foundation
import HaloKit

/// The text under a node. Line 1: state and time in state. Line 2: tasks, lines and cost. Line 3: branch and checks.
enum Captions {
    static let separator = " · "
    static let minus = "\u{2212}"

    /// The name at its size, times `scale` below zoom 1, so it keeps its size on screen.
    static func name(_ node: Node, _ look: NodeLook, _ options: GraphOptions, scale: CGFloat = 1) -> CaptionLine {
        var size = CGFloat(SessionGeometry(tokens: SessionDrawing.tokens(of: node)).nameSize)
        var tone = Tokens.Text.primary
        switch look {
        case .dormant:
            tone = Tokens.Text.tertiary
            size = max(size, TypeScale.tertiaryMinimum)
        case .idle, .sleeping:
            tone = Tokens.Text.secondary
        default:
            break
        }
        var line = CaptionLine([TextRun(node.name, tone)], TextStyle.ui(size, .semibold).scaled(options.textSize * scale))
        line.tracking = TypeScale.nameTracking * size * scale
        return line
    }

    static func session(_ node: Node, _ look: NodeLook, _ context: DrawingContext) -> [CaptionLine] {
        guard look != .dormant, look != .gone else { return [] }
        let attended = context.attends(node.id)
        let style = TextStyle.ui(TypeScale.caption, .regular).scaled(context.options.textSize)
        let mono = TextStyle.mono(TypeScale.caption, .regular).scaled(context.options.textSize)
        var lines: [CaptionLine] = []
        if attended || context.zoom >= Metrics.captionZoom {
            lines.append(CaptionLine([firstRun(node, look, context)], style))
        }
        if showsSecondLine(node.id, context), let text = readings(node, look, context) {
            lines.append(CaptionLine([TextRun(text, Tokens.Text.secondary)], mono))
        }
        if showsBranch(node, context), var line = branch(node.facts) {
            line.style = mono
            lines.append(line)
        }
        return lines
    }

    static func showsSecondLine(_ id: NodeID, _ context: DrawingContext) -> Bool {
        if context.focused == id { return true }
        switch context.options.secondLine {
        case .always: return context.attends(id) || context.zoom >= Metrics.captionZoom
        case .hover: return context.attends(id)
        case .never: return false
        }
    }

    static func showsBranch(_ node: Node, _ context: DrawingContext) -> Bool {
        guard !context.labelledBranches.contains(node.project) else { return false }
        return context.attends(node.id) || context.zoom >= Metrics.detailZoom
    }

    /// Line 1. With the countdown off, a sleeping session reads its time asleep.
    static func firstRun(_ node: Node, _ look: NodeLook, _ context: DrawingContext) -> TextRun {
        let plainSleep = look == .sleeping && !context.options.countdown && !node.flags.contains(.error)
        guard plainSleep else { return stateRun(node, look, context.now) }
        return TextRun(timed(label(node, look), node, context.now), Tokens.Text.primary)
    }

    /// The state label with the time in state, in the tone of the state.
    static func stateRun(_ node: Node, _ look: NodeLook, _ now: Date) -> TextRun {
        if node.flags.contains(.error) {
            return TextRun(timed("Error", node, now), Tokens.State.error)
        }
        if node.flags.contains(.compacting) {
            return TextRun("Compacting", Tokens.Text.primary)
        }
        if look == .sleeping {
            let left = node.facts.wake.map { $0.at.timeIntervalSince(now) } ?? 0
            return TextRun("Next run in " + countdown(left), Tokens.Text.primary)
        }
        let tone = look == .needsYou ? Tokens.State.needsYou : Tokens.Text.primary
        return TextRun(timed(label(node, look), node, now), tone)
    }

    static func timed(_ label: String, _ node: Node, _ now: Date) -> String {
        label + separator + duration(now.timeIntervalSince(node.since))
    }

    /// The one label of each state.
    static func label(_ node: Node, _ look: NodeLook) -> String {
        switch look {
        case .thinking: return "Thinking"
        case .tool: return toolLabel(node.facts.tool)
        case .needsYou: return "Needs you"
        case .sleeping: return "Sleeping"
        case .dormant: return "Dormant"
        default: return "Idle"
        }
    }

    /// The verb of the call in flight, plus its summary.
    static func toolLabel(_ call: ToolCall?) -> String {
        guard let call else { return "Working" }
        let summary = call.summary.split(separator: "\n").first.map(String.init) ?? ""
        return summary.isEmpty ? verb(call.verb) : verb(call.verb) + " " + shortened(summary)
    }

    static func verb(_ verb: ToolVerb) -> String {
        switch verb {
        case .run: "Running"
        case .write: "Editing"
        case .read: "Reading"
        case .search: "Searching"
        case .fetch: "Fetching"
        case .message: "Messaging"
        case .spawn, .call, .other: "Calling"
        }
    }

    /// A summary keeps its last 28 characters, so a long path keeps its file name.
    static func shortened(_ text: String) -> String {
        let limit = 28
        guard text.count > limit else { return text }
        return "…" + text.suffix(limit - 1)
    }

    /// Tasks, lines and cost. A part with no reading is left out, with its separator.
    static func readings(_ node: Node, _ look: NodeLook, _ context: DrawingContext) -> String? {
        var parts: [String] = []
        if look == .sleeping, let every = node.facts.wake?.every { parts.append("Every " + duration(every)) }
        if let tasks = node.facts.tasks, tasks.total > 0 {
            parts.append(tasks.done >= tasks.total ? "Done" : "\(tasks.done)/\(tasks.total)")
        }
        if let lines = node.facts.lines { parts.append("+\(lines.added) \(minus)\(lines.removed)") }
        if context.options.showCost, let cost = cost(of: node, context) {
            parts.append((node.facts.costIsEstimate ? "≈" : "") + money(cost, context.options.currency))
        }
        return parts.isEmpty ? nil : parts.joined(separator: separator)
    }

    /// The branch and the check state of its pull request.
    static func branch(_ facts: Facts) -> CaptionLine? {
        guard let branch = facts.branch else { return nil }
        let mono = TextStyle.mono(TypeScale.caption, .regular)
        guard let review = facts.review else {
            return CaptionLine([TextRun(branch, Tokens.Text.secondary)], mono)
        }
        let text = branch + separator + "PR #\(review.number)"
        return CaptionLine([TextRun(text, Tokens.Text.secondary)], mono, symbol: symbol(review.checks))
    }

    static func symbol(_ checks: Review.Checks) -> CaptionSymbol? {
        switch checks {
        case .passed: .check
        case .failed: .cross
        case .pending: .clock
        case .none: nil
        }
    }

    static func money(_ cost: Decimal, _ symbol: String = "$") -> String {
        symbol + String(format: "%.2f", NSDecimalNumber(decimal: cost).doubleValue)
    }

    /// The cost of Cost for: today's share, the session's own, or with every session it came from.
    static func cost(of node: Node, _ context: DrawingContext) -> Decimal? {
        guard let spent = node.facts.cost else { return nil }
        switch context.options.costFor {
        case .session: return spent
        case .today: return max(0, spent - (context.costBaseline[node.id] ?? 0))
        case .all: return spent + earlier(node.id, context.world)
        }
    }

    /// The cost of the sessions this one came from by resume, fork or clear.
    static func earlier(_ id: NodeID, _ world: World) -> Decimal {
        var seen: Set<NodeID> = [id]
        var next = [id]
        for _ in 0..<world.nodes.count where !next.isEmpty {
            let sources = world.edges.values.filter { $0.kind == .becomes && next.contains($0.to) && !seen.contains($0.from) }.map(\.from)
            seen.formUnion(sources)
            next = sources
        }
        return seen.subtracting([id]).compactMap { world.nodes[$0]?.facts.cost }.reduce(0, +)
    }

    /// Relative time: 30s, 4m, 2h, 3d.
    static func duration(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3_600 { return "\(seconds / 60)m" }
        if seconds < 86_400 { return "\(seconds / 3_600)h" }
        return "\(seconds / 86_400)d"
    }

    /// A countdown as m:ss.
    static func countdown(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds.rounded(.up)))
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}
