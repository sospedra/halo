import Foundation

/// One difference between the recorded payloads and the fixtures, or one failed check of the run.
struct CanaryFinding: Hashable, Sendable, CustomStringConvertible {
    enum Kind: String, Sendable {
        case missingEvent = "missing event"
        case newEvent = "new event"
        case newTool = "new tool"
        case removedKey = "removed key"
        case addedKey = "added key"
        case changedType = "changed type"
        case failedCheck = "failed check"
    }

    let kind: Kind
    let subject: String
    let detail: String
    let breaks: Bool

    var description: String {
        "\(breaks ? "BREAKS" : "note  ")  \(kind.rawValue): \(subject): \(detail)"
    }
}

/// An event the scripted session must fire, and the tool it must name.
struct CanaryExpectation: Hashable, Sendable {
    let event: String
    let tool: String?

    init(_ event: String, _ tool: String? = nil) {
        self.event = event
        self.tool = tool
    }

    func matches(_ sample: CanarySample) -> Bool {
        sample.event == event && (tool == nil || sample.tool == tool)
    }

    var subject: String {
        tool.map { "\(event)(\($0))" } ?? event
    }
}

/// What the fixtures of one event say: the paths every payload has, and every type seen at each path.
struct CanaryBaseline: Sendable {
    let always: Set<String>
    let seen: [String: Set<String>]

    init(_ samples: [CanarySample]) {
        always = samples.dropFirst().reduce(samples.first?.shape.paths ?? []) { $0.intersection($1.shape.paths) }
        seen = samples.reduce(into: [:]) { seen, sample in seen.merge(sample.shape.types) { $0.union($1) } }
    }

    /// Paths every fixture has and the payload lacks. Keys of array items are left out: an array may be empty.
    func removed(from shape: CanaryShape) -> [String] {
        Self.outermost(always.subtracting(shape.paths).filter { !$0.contains("[]") })
    }

    /// Paths no fixture has.
    func added(to shape: CanaryShape) -> [String] {
        Self.outermost(shape.paths.subtracting(seen.keys))
    }

    /// Paths with a type no fixture has there, with the types before and now.
    func retyped(in shape: CanaryShape) -> [(path: String, detail: String)] {
        shape.types.keys.sorted().compactMap { path in
            guard let before = seen[path], let now = shape.types[path], !now.isSubset(of: before) else { return nil }
            return (path, "\(path) was \(before.sorted().joined(separator: "|")), is \(now.sorted().joined(separator: "|"))")
        }
    }

    /// The paths whose parent is not in the set too, so a removed object reads as one finding.
    static func outermost(_ paths: Set<String>) -> [String] {
        paths.filter { path in CanaryShape.parent(of: path).map { !paths.contains($0) } ?? true }.sorted()
    }
}

/// Compares the shape of each recorded payload with the fixtures of the same event (§ Risks and fixes).
struct CanaryCompare: Sendable {
    let fixtures: [CanarySample]

    /// Every difference, once, in a stable order: missing events, new events, then each payload's keys.
    func findings(for recorded: [CanarySample], expecting expected: [CanaryExpectation]) -> [CanaryFinding] {
        var seen = Set<CanaryFinding>()
        let all = missing(expected, in: recorded) + newEvents(in: recorded) + recorded.flatMap(differences)
        return all.filter { seen.insert($0).inserted }
    }

    /// A renamed or dropped event shows as a missing one. It breaks the mapping when Halo maps it.
    func missing(_ expected: [CanaryExpectation], in recorded: [CanarySample]) -> [CanaryFinding] {
        expected.filter { want in !recorded.contains(where: want.matches) }.map { want in
            CanaryFinding(
                kind: .missingEvent, subject: want.subject, detail: "the session never sent it",
                breaks: CanaryKeys.mapped.contains(want.event)
            )
        }
    }

    /// An event no fixture holds. Halo maps an event it does not know to an unknown event.
    func newEvents(in recorded: [CanarySample]) -> [CanaryFinding] {
        let known = Set(fixtures.map(\.event))
        return Set(recorded.map(\.event)).subtracting(known).sorted().map { event in
            let detail = CanaryKeys.mapped.contains(event) ? "Halo maps it, but no fixture holds it" : "Halo maps it to an unknown event"
            return CanaryFinding(kind: .newEvent, subject: event, detail: detail, breaks: false)
        }
    }

    func differences(_ sample: CanarySample) -> [CanaryFinding] {
        let peers = fixtures.filter { $0.event == sample.event }
        guard !peers.isEmpty else { return [] }
        let sameTool = peers.filter { $0.tool == sample.tool }
        guard sameTool.isEmpty else { return compare(sample.shape, sample, with: sameTool) }
        let note = CanaryFinding(kind: .newTool, subject: sample.subject, detail: "no fixture names this tool", breaks: false)
        return [note] + compare(sample.shape.withoutToolFields(), sample, with: peers.map(Self.withoutToolFields))
    }

    private func compare(_ shape: CanaryShape, _ sample: CanarySample, with peers: [CanarySample]) -> [CanaryFinding] {
        let baseline = CanaryBaseline(peers)
        let watched = CanaryKeys.watched(event: sample.event, tool: sample.tool)
        let finding = { (kind: CanaryFinding.Kind, detail: String, breaks: Bool) in
            CanaryFinding(kind: kind, subject: sample.subject, detail: detail, breaks: breaks)
        }
        let removed = baseline.removed(from: shape).map { finding(.removedKey, $0, CanaryKeys.reads($0, in: watched)) }
        let retyped = baseline.retyped(in: shape).map { finding(.changedType, $0.detail, watched.contains($0.path)) }
        let added = baseline.added(to: shape).map { finding(.addedKey, $0, false) }
        return removed + retyped + added
    }

    private static func withoutToolFields(_ sample: CanarySample) -> CanarySample {
        CanarySample(event: sample.event, tool: sample.tool, shape: sample.shape.withoutToolFields())
    }
}

extension CanarySample {
    init(event: String, tool: String?, shape: CanaryShape) {
        self.event = event
        self.tool = tool
        self.shape = shape
    }
}
