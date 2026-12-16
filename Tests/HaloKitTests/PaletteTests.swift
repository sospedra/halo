import HaloKit
import XCTest

/// Palette.assign, as a table, and the property test of rule 2.
final class PaletteTests: XCTestCase {
    func session(_ n: Int) -> Node { Kit.node(NodeID("claude-code/session/\(n)"), state: "live.idle", name: "s\(n)") }

    func graph(_ nodes: [Node], _ links: [(NodeID, NodeID, EdgeKind)]) -> ([NodeID: Node], [EdgeID: Edge]) {
        let nodeMap = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        let edgeMap = Dictionary(uniqueKeysWithValues: links.map { from, to, kind in
            (EdgeID(from: from, to: to, kind: kind), Edge(from: from, to: to, kind: kind, last: Kit.t0))
        })
        return (nodeMap, edgeMap)
    }

    func test_newSessionsTakeTheLeastUsedFinishInTableOrder() {
        let (nodes, edges) = graph((1...7).map(session), [])
        let colors = Palette.assign(nodes, edges, previous: [:])
        let order = (1...7).map { colors[NodeID("claude-code/session/\($0)")] }
        XCTAssertEqual(order, [.sierra, .alpine, .lavender, .blush, .glacier, .sierra, .alpine])
    }

    func test_keptFinishSurvivesUnlessALinkForbidsIt() {
        let (a, b) = (session(1), session(2))
        let previous: [NodeID: Finish] = [a.id: .blush, b.id: .blush]
        let (nodes, apart) = graph([a, b], [])
        XCTAssertEqual(Palette.assign(nodes, apart, previous: previous), previous)
        let (_, linked) = graph([a, b], [(a.id, b.id, .talks)])
        let colors = Palette.assign(nodes, linked, previous: previous)
        XCTAssertEqual(colors[a.id], .blush)
        XCTAssertNotEqual(colors[b.id], .blush)
    }

    func test_sharedArtifactOrConnectionKeepsSessionsApart() {
        let (a, b) = (session(1), session(2))
        let doc = Kit.node(NodeID("claude-code/artifact/plan.md"), .artifact, state: "fresh", owner: a.id)
        let sub = Kit.node(NodeID("claude-code/subagent/x"), .subagent, state: "live.idle", owner: b.id)
        let (nodes, edges) = graph([a, b, doc, sub], [(a.id, doc.id, .owns), (sub.id, doc.id, .uses)])
        let colors = Palette.assign(nodes, edges, previous: [a.id: .sierra, b.id: .sierra])
        XCTAssertNotEqual(colors[a.id], colors[b.id])
        XCTAssertNil(colors[doc.id])
        XCTAssertNil(colors[sub.id])
    }

    func test_whenAllFiveAreForbiddenTheLeastUsedAmongNeighborsWins() {
        let center = session(0)
        let ring = (1...6).map(session)
        let previous = Dictionary(uniqueKeysWithValues: zip(ring.map(\.id), [Finish.sierra, .alpine, .lavender, .blush, .glacier, .glacier]))
        let (nodes, edges) = graph([center] + ring, ring.map { (center.id, $0.id, .talks) })
        XCTAssertEqual(Palette.assign(nodes, edges, previous: previous)[center.id], .sierra)
    }

    /// Rule 2 holds on random graphs where five finishes suffice: no session links to more than four others.
    func test_paletteNeverSharesAFinishAcrossALink() {
        var random = SeededRandom(seed: 42)
        for round in 0..<300 {
            var nodes: [Node] = []
            var links: [(NodeID, NodeID, EdgeKind)] = []
            var degree: [NodeID: Int] = [:]
            var previous: [NodeID: Finish] = [:]
            for n in 0..<random.next(below: 24) + 2 {
                let node = session(round * 100 + n)
                nodes.append(node)
                if random.next(below: 2) == 0 { previous[node.id] = Finish.allCases[random.next(below: 5)] }
            }
            for _ in 0..<random.next(below: 40) {
                let a = nodes[random.next(below: nodes.count)].id
                let b = nodes[random.next(below: nodes.count)].id
                guard a != b, degree[a, default: 0] < 4, degree[b, default: 0] < 4,
                      !links.contains(where: { Set([$0.0, $0.1]) == Set([a, b]) }) else { continue }
                links.append((a, b, random.next(below: 2) == 0 ? .talks : .becomes))
                degree[a, default: 0] += 1
                degree[b, default: 0] += 1
            }
            let (nodeMap, edgeMap) = graph(nodes, links)
            let colors = Palette.assign(nodeMap, edgeMap, previous: previous)
            XCTAssertEqual(colors.count, nodes.count, "round \(round)")
            for (a, b, _) in links { XCTAssertNotEqual(colors[a], colors[b], "round \(round): \(a) and \(b)") }
            for (id, finish) in previous where !links.contains(where: { $0.0 == id || $0.1 == id }) {
                XCTAssertEqual(colors[id], finish, "round \(round): an unlinked node keeps its finish")
            }
        }
    }
}

/// A small deterministic generator, so the property test needs no clock and fails the same way each run.
struct SeededRandom {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next(below bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }
}
