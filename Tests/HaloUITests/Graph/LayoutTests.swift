import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// The force layout, the orbit, pinning and the camera.
@MainActor final class LayoutTests: XCTestCase {
    private func settled(_ name: String = "busy") throws -> (World, GraphScene) {
        let world = try Scenes.world(name)
        let scene = Scenes.scene(world)
        scene.layout.settle()
        try XCTUnwrap(Headless(scene: scene)).frame(at: 0)
        return (world, scene)
    }

    private func point(_ scene: GraphScene, _ world: World, _ name: String) throws -> CGPoint {
        let id = try XCTUnwrap(world.nodes.values.first { $0.name == name }).id
        return try XCTUnwrap(scene.position(of: id), name)
    }

    func test_R1_theLayoutSettlesAndSleeps() throws {
        let (world, scene) = try settled()
        let frame = scene.layout.current()
        XCTAssertEqual(Set(frame.ids), Set(world.nodes.keys))
        XCTAssertTrue(frame.points.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        XCTAssertFalse(scene.layout.current().asleep, "owned things orbit their working owners")
    }

    func test_R1_eachProjectFormsOneCluster() throws {
        let (world, scene) = try settled()
        let webPerf = try point(scene, world, "web-perf")
        let sameProject = try point(scene, world, "auth-statechart")
        let otherProject = try point(scene, world, "halo-core")
        XCTAssertLessThan(hypot(webPerf.x - sameProject.x, webPerf.y - sameProject.y), hypot(webPerf.x - otherProject.x, webPerf.y - otherProject.y))
    }

    func test_R1_sessionsKeepApart() throws {
        let (world, scene) = try settled()
        let sessions = world.nodes.values.filter { $0.kind == .session }
        for a in sessions {
            for b in sessions where a.id.raw < b.id.raw {
                let pa = try XCTUnwrap(scene.position(of: a.id))
                let pb = try XCTUnwrap(scene.position(of: b.id))
                let ra = try XCTUnwrap(scene.drawing(of: a.id)).radius
                let rb = try XCTUnwrap(scene.drawing(of: b.id)).radius
                XCTAssertGreaterThan(Double(hypot(pa.x - pb.x, pa.y - pb.y)), ra + rb, "\(a.name) and \(b.name) overlap")
            }
        }
    }

    func test_R1_ownedThingsOrbitAWorkingOwner() throws {
        let layout = ForceLayout(runsInBackground: false)
        let owner = NodeID("owner")
        let owned = NodeID("owned")
        var topology = LayoutTopology()
        var center = LayoutNode(id: owner, radius: 40, charge: 1)
        center.project = ProjectID("p")
        var satellite = LayoutNode(id: owned, radius: 20, charge: 0.1)
        satellite.owner = owner
        topology.nodes = [center, satellite]
        topology.links = [LayoutLink(from: owner, to: owned, length: 60)]
        topology.projects = [ProjectID("p")]
        layout.load(topology)
        layout.settle()
        let before = try XCTUnwrap(layout.current().point(of: owned)) - (layout.current().point(of: owner) ?? .zero)
        layout.orbit([owned: owner])
        layout.advance(ticks: Int(LayoutMetrics.ticksPerSecond))
        let after = try XCTUnwrap(layout.current().point(of: owned)) - (layout.current().point(of: owner) ?? .zero)
        let turned = Double(atan2(after.y, after.x) - atan2(before.y, before.x))
        XCTAssertEqual(abs(remainder(turned, 2 * .pi)), Motion.orbitSpeed, accuracy: 0.01)
        layout.orbit([:])
        layout.settle()
        XCTAssertTrue(layout.current().asleep, "with no working owner the simulation sleeps")
    }

    func test_R1_aDroppedNodeStaysPinnedUntilFreed() throws {
        let (world, scene) = try settled()
        let id = try XCTUnwrap(world.nodes.values.first { $0.name == "migrations" }).id
        let spot = CGPoint(x: 900, y: -600)
        scene.layout.pin(id, at: spot, dragging: false)
        scene.layout.settle()
        let pinned = try XCTUnwrap(scene.layout.current().point(of: id))
        XCTAssertEqual(Double(pinned.x), 900, accuracy: 0.01)
        XCTAssertEqual(Double(pinned.y), -600, accuracy: 0.01)
        XCTAssertTrue(scene.layout.isPinned(id))
        scene.layout.free(id)
        scene.layout.settle()
        XCTAssertFalse(scene.layout.isPinned(id))
        XCTAssertNotEqual(scene.layout.current().point(of: id), pinned)
    }

    func test_R1_fitShowsTheWholeGraphClearOfTheToolbar() throws {
        let (_, scene) = try settled()
        scene.fit(animated: false)
        let bounds = try XCTUnwrap(scene.contentBounds())
        let pose = scene.pose
        let halfWidth = scene.size.width / 2 / pose.zoom
        let halfHeight = scene.size.height / 2 / pose.zoom
        XCTAssertGreaterThanOrEqual(bounds.minX, pose.center.x - halfWidth)
        XCTAssertLessThanOrEqual(bounds.maxX, pose.center.x + halfWidth)
        XCTAssertGreaterThanOrEqual(bounds.minY, pose.center.y - halfHeight)
        XCTAssertLessThanOrEqual(bounds.maxY, pose.center.y + halfHeight)
        XCTAssertLessThanOrEqual(pose.zoom, Metrics.fitZoomLimit)
    }

    func test_R1_zoomStaysBetweenAQuarterAndFour() {
        var pose = CameraPose(center: .zero, zoom: 1)
        pose = pose.zoomed(by: 100, around: CGPoint(x: 10, y: 10))
        XCTAssertEqual(pose.zoom, 4)
        pose = pose.zoomed(by: 0.001, around: .zero)
        XCTAssertEqual(pose.zoom, 0.25)
    }

    func test_R1_zoomKeepsThePointUnderThePointer() {
        let pose = CameraPose(center: CGPoint(x: 100, y: 50), zoom: 1)
        let anchor = CGPoint(x: 300, y: -20)
        let zoomed = pose.zoomed(by: 2, around: anchor)
        XCTAssertEqual(zoomed.zoom, 2)
        XCTAssertEqual((anchor.x - zoomed.center.x) * zoomed.zoom, (anchor.x - pose.center.x) * pose.zoom, accuracy: 1e-9)
        XCTAssertEqual((anchor.y - zoomed.center.y) * zoomed.zoom, (anchor.y - pose.center.y) * pose.zoom, accuracy: 1e-9)
    }

    func test_R1_theCameraEasesIn350ms() throws {
        let (_, scene) = try settled()
        let headless = try XCTUnwrap(Headless(scene: scene))
        let target = CameraPose(center: CGPoint(x: 200, y: 100), zoom: 2)
        scene.move(to: target)
        headless.frame(at: 1)
        headless.frame(at: 1.175)
        XCTAssertNotEqual(scene.pose, target)
        headless.frame(at: 1.4)
        XCTAssertEqual(scene.pose, target)
    }

    func test_R1_aClickHitsASmallNodeWithin14Points() throws {
        let world = try Scenes.world("busy")
        var lone = World(at: world.at)
        let subagent = try XCTUnwrap(world.nodes.values.first { $0.name == "bundle-scan" })
        lone.nodes[subagent.id] = subagent
        let scene = Scenes.scene(lone)
        scene.layout.settle()
        try XCTUnwrap(Headless(scene: scene)).frame(at: 0)
        XCTAssertEqual(try XCTUnwrap(scene.drawing(of: subagent.id)).radius, 7)
        let center = try XCTUnwrap(scene.position(of: subagent.id))
        XCTAssertEqual(scene.node(at: CGPoint(x: center.x + 13.5, y: center.y)), subagent.id)
        XCTAssertNil(scene.node(at: CGPoint(x: center.x + 14.5, y: center.y)))
    }

    // MARK: - Labels and clusters

    /// The busy world, and the World the busy-day replay leaves, as the app window shows them: 1280 by 800,
    /// at the fit, the inspector closed, the layout ticking beside the frames while the camera fits twice.
    func test_busyWorldHasNoOverlappingLabels() throws {
        for stream in [[try Scenes.world("busy")], try Scenes.busyDayStream()] {
            let world = try XCTUnwrap(stream.last)
            let (scene, _) = try Scenes.appSettled(stream, events: try Scenes.recentEvents(before: world.at))
            let marks = scene.marks()
            print("APP zoom=\(scene.pose.zoom)")
            XCTAssertTrue(marks.contains { $0.kind == .captions }, "the fitted busy world shows captions")
            XCTAssertEqual(Set(marks.compactMap(\.project)).count, 4, "one label per project")
            XCTAssertEqual(Self.overlaps(marks, world), [])
        }
    }

    /// The busy world in the app window, fitted clear of the chrome: the top row, one or two banners under it, the usage
    /// capsule and an open inspector. After the layout settles, no node and no text sits under any of them.
    func test_aFitKeepsNodesAndLabelsClearOfTheChrome() throws {
        let world = try Scenes.world("busy")
        let usage = NSHostingView(rootView: UsageCapsuleView(world: world).fixedSize()).fittingSize
        let size = Metrics.window
        let capsule = CGRect(
            x: ToolbarMetrics.margin, y: size.height - ToolbarMetrics.margin - usage.height, width: usage.width, height: usage.height
        )
        XCTAssertGreaterThan(usage.height, 30)
        let inspector = InspectorMetrics.width + 2 * InspectorMetrics.margin
        for chrome in [GraphChrome(), GraphChrome(banners: 1), GraphChrome(inspector: inspector, banners: 2)] {
            let (scene, _) = try Scenes.appSettled([world], events: try Scenes.recentEvents(before: world.at), chrome: chrome)
            let view = ViewSpace(scene: scene)
            let covered = chrome.frames(in: size) + [capsule]
            for mark in scene.marks() {
                let frame = view.rect(mark.frame)
                let name = mark.node.flatMap { world.nodes[$0]?.name } ?? mark.project?.raw ?? "?"
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(frame), "\(name) \(mark.kind) leaves the window, \(chrome)")
                XCTAssertFalse(covered.contains { $0.intersects(frame) }, "\(name) \(mark.kind) sits under the chrome, \(chrome)")
            }
        }
    }

    /// The app once held a process under its session's caption: its label met the caption, its square met the name,
    /// and each pair pushed it another way. Two footprints part in one direction that clears every part at once.
    func test_aProcessUnderItsSessionsCaptionMovesClear() throws {
        let session = NodeID("session")
        let process = NodeID("process")
        var owner = LayoutNode(id: session, radius: 56, charge: 1)
        owner.project = ProjectID("p")
        owner.cluster = ProjectID("p")
        var footprint = Footprint(body: CGRect(x: -31.8, y: -31.8, width: 63.6, height: 63.6))
        footprint.name = CGRect(x: -42, y: -46.8, width: 84, height: 33.1)
        footprint.captions = CGRect(x: -56, y: -93.4, width: 112, height: 42.6)
        owner.footprint = footprint
        var owned = LayoutNode(id: process, radius: 1, charge: 0.1)
        owned.owner = session
        owned.cluster = ProjectID("p")
        var label = Footprint(body: CGRect(x: -14, y: -14, width: 28, height: 28))
        label.captions = CGRect(x: -44, y: -33.6, width: 88, height: 20.6)
        owned.footprint = label
        var topology = LayoutTopology()
        topology.nodes = [owner, owned]
        topology.links = [LayoutLink(from: session, to: process, length: 58)]
        topology.projects = [ProjectID("p")]
        let layout = ForceLayout(runsInBackground: false)
        layout.load(topology)
        layout.pin(session, at: .zero, dragging: false)
        layout.pin(process, at: CGPoint(x: 43.6, y: -44.2), dragging: false)
        layout.free(process)
        layout.free(session)
        layout.settle()
        let frame = layout.current()
        let a = try XCTUnwrap(frame.point(of: session))
        let b = try XCTUnwrap(frame.point(of: process))
        for partA in footprint.parts {
            for partB in label.parts {
                let placedA = partA.offsetBy(dx: CGFloat(a.x), dy: CGFloat(a.y))
                let placedB = partB.offsetBy(dx: CGFloat(b.x), dy: CGFloat(b.y))
                XCTAssertFalse(placedA.insetBy(dx: 0.5, dy: 0.5).intersects(placedB), "\(partA) meets \(partB)")
            }
        }
    }

    /// At the crowded world's fit, far below zoom 1, every name that shows keeps 11 pt or more on screen.
    /// A name too long for its ring at that size hides, shows with the focus, and VoiceOver still reads it.
    func test_A7_namesKeepTheirSizeOnScreenBelowZoom1() throws {
        let world = try Scenes.world(file: "3e/crowded.json")
        let (scene, headless) = try Scenes.fitted(world)
        XCTAssertLessThan(scene.pose.zoom, 0.6)
        let texts = scene.texts()
        XCTAssertTrue(texts.allSatisfy { $0.size >= TypeScale.minimum - 0.01 }, "\(texts.filter { $0.size < TypeScale.minimum })")
        let sessions = world.nodes.values.filter { $0.kind == .session }
        let hidden = sessions.filter { scene.drawing(of: $0.id)?.name == nil }
        let shown = sessions.filter { session in texts.contains { $0.text == session.name } }
        XCTAssertFalse(hidden.isEmpty, "a name with no room on its ring hides")
        XCTAssertFalse(shown.isEmpty, "a name that fits its ring shows")
        let quiet = try XCTUnwrap(hidden.first)
        scene.focused = quiet.id
        headless.frame(at: 100)
        let named = try XCTUnwrap(scene.texts().first { $0.text.hasPrefix(String(quiet.name.prefix(4))) && $0.size >= TypeScale.minimum - 0.01 })
        XCTAssertGreaterThanOrEqual(named.size, TypeScale.minimum - 0.01, "the focus shows the name at its size")
        XCTAssertNotNil(scene.drawing(of: quiet.id)?.name)
        XCTAssertTrue(NodeSpeech.make(quiet, in: world, looks: ChartLooks()).label.hasPrefix(quiet.name + ", "))
    }

    func test_crowdedWorldStaysReadable() throws {
        let world = try Scenes.world(file: "3e/crowded.json")
        let (scene, _) = try Scenes.fitted(world)
        let marks = scene.marks()
        XCTAssertEqual(Self.overlaps(marks, world), [])
        let projects = Set(world.nodes.values.map(\.project))
        XCTAssertEqual(projects.count, 12)
        let boxes = try projects.map { project in (project, try XCTUnwrap(Self.box(of: project, marks, world))) }
        for (index, a) in boxes.enumerated() {
            for b in boxes[(index + 1)...] {
                XCTAssertFalse(a.1.intersects(b.1), "\(a.0.raw) and \(b.0.raw) share space")
            }
        }
        for project in projects { try assertCompact(project, scene, world, marks) }
        print("CROWDED zoom=\(scene.pose.zoom)")
        XCTAssertGreaterThanOrEqual(scene.pose.zoom, 0.4, "the fit shows names at a readable size")
    }

    /// The project filter draws every other project's nodes, lines and label at 25%, and nil shows all again.
    func test_projectFilterDimsOtherProjects() throws {
        let world = try Scenes.world("busy")
        let (scene, headless) = try Scenes.fitted(world)
        let lantern = try XCTUnwrap(world.nodes.values.first { $0.name == "web-perf" })
        let halo = try XCTUnwrap(world.nodes.values.first { $0.name == "halo-core" })
        let owned = try XCTUnwrap(world.edges.values.first { $0.from == halo.id && $0.kind == .owns })
        let full = try XCTUnwrap(scene.line(of: owned.id)).opacity
        scene.projectFilter = lantern.project
        headless.frame(at: 100)
        XCTAssertEqual(try XCTUnwrap(scene.opacity(of: lantern.id)), 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(scene.opacity(of: halo.id)), Metrics.filteredOpacity, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(scene.line(of: owned.id)).opacity, full * Metrics.filteredOpacity, accuracy: 0.001)
        scene.projectFilter = nil
        headless.frame(at: 101)
        XCTAssertEqual(try XCTUnwrap(scene.opacity(of: halo.id)), 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(scene.line(of: owned.id)).opacity, full, accuracy: 0.001)
    }

    /// Cards beside auth-statechart, which asks, and beside halo-core, in another part of the sky. Each card keeps clear
    /// of every node and every piece of text, of the other card, and of the toolbar and usage capsule.
    /// A card beside web-perf, in the busiest corner, finds no clear spot: it still covers neither its own node
    /// nor another card, and it leaves the card of auth-statechart clear.
    func test_cardsAvoidNodesAndEachOther() throws {
        let world = try Scenes.world("busy")
        let (scene, _) = try Scenes.fitted(world, events: try Scenes.recentEvents(before: world.at))
        let board = AskBoard(looks: TestLooks(), world: world)
        let row = try XCTUnwrap(board.requests.first)
        XCTAssertEqual(world.nodes[row.node]?.name, "auth-statechart")
        let size = NSHostingView(rootView: NodeCard(row: row, now: world.at, actions: AskActions(send: { _ in })).fixedSize()).fittingSize
        XCTAssertGreaterThan(size.height, 100)
        let view = ViewSpace(scene: scene)
        let marks = scene.marks().map { (mark: $0, frame: view.rect($0.frame)) }
        let room = CardPlacement.room(in: CGRect(origin: .zero, size: scene.size))
        let apart = try cards(["auth-statechart", "halo-core"], size, view, marks.map(\.frame), room, world)
        for card in apart {
            XCTAssertFalse(marks.contains { $0.frame.insetBy(dx: 0.5, dy: 0.5).intersects(card.frame) }, "the card of \(card.name) covers the graph")
        }
        let crowded = try cards(["auth-statechart", "web-perf"], size, view, marks.map(\.frame), room, world)
        XCTAssertFalse(marks.contains { $0.frame.insetBy(dx: 0.5, dy: 0.5).intersects(crowded[0].frame) }, "the asking card stays clear")
        for card in crowded {
            let own = marks.filter { $0.mark.node == card.node }
            XCTAssertFalse(own.contains { $0.frame.intersects(card.frame) }, "the card of \(card.name) covers its own node")
        }
    }

    /// Places cards beside the named sessions, and checks what every placement keeps: the room, no other card, a spot beside its node.
    private func cards(
        _ names: [String], _ size: CGSize, _ view: ViewSpace, _ obstacles: [CGRect], _ room: CGRect, _ world: World
    ) throws -> [(name: String, node: NodeID, frame: CGRect)] {
        let requests = try names.map { name in
            let node = try XCTUnwrap(world.nodes.values.first { $0.name == name })
            return CardPlacement.Request(node: node.id, anchor: try view.anchor(node.id), size: size)
        }
        let frames = CardPlacement.place(requests, avoiding: obstacles, in: room).map(\.frame)
        for (index, frame) in frames.enumerated() {
            XCTAssertTrue(room.contains(frame), "the card of \(names[index]) stays clear of the chrome")
            for other in frames[(index + 1)...] { XCTAssertFalse(frame.intersects(other), "the card of \(names[index]) covers another card") }
            let anchor = requests[index].anchor
            let gap = max(frame.minX - anchor.center.x, anchor.center.x - frame.maxX, frame.minY - anchor.center.y, anchor.center.y - frame.maxY)
            XCTAssertLessThanOrEqual(gap, anchor.radius + Metrics.Card.nodeGap + 6 * 32, "the card of \(names[index]) sits beside its node")
        }
        return zip(names, zip(requests, frames)).map { ($0, $1.0.node, $1.1) }
    }

    /// A project's sessions sit nearer their own centroid than any other's, its label sits right over them,
    /// and its dormant sessions sit further out than its live ones.
    private func assertCompact(_ project: ProjectID, _ scene: GraphScene, _ world: World, _ marks: [GraphMark]) throws {
        let sessions = world.nodes.values.filter { $0.kind == .session && $0.project == project }
        let points = try sessions.map { try XCTUnwrap(scene.position(of: $0.id)) }
        let center = Self.centroid(points)
        for (session, point) in zip(sessions, points) {
            let own = hypot(point.x - center.x, point.y - center.y)
            for other in Set(world.nodes.values.map(\.project)).subtracting([project]) {
                let theirs = Self.centroid(try world.nodes.values.filter { $0.kind == .session && $0.project == other }.map { try XCTUnwrap(scene.position(of: $0.id)) })
                XCTAssertLessThan(own, hypot(point.x - theirs.x, point.y - theirs.y), "\(session.name) strays from \(project.raw)")
            }
        }
        let label = try XCTUnwrap(marks.first { $0.project == project }).frame
        let tops = marks.filter { mark in mark.kind == .shape && sessions.contains { $0.id == mark.node } }.map(\.frame)
        let top = try XCTUnwrap(tops.map(\.maxY).max())
        XCTAssertTrue((0...20).contains(label.minY - top), "the label of \(project.raw) sits right over its sessions")
        let span = try XCTUnwrap(tops.map(\.minX).min())...XCTUnwrap(tops.map(\.maxX).max())
        XCTAssertTrue(span.contains(label.midX), "the label of \(project.raw) is centered on its sessions")
        let live = zip(sessions, points).filter { $0.0.state != "dormant" }.map { hypot($0.1.x - center.x, $0.1.y - center.y) }
        let dormant = zip(sessions, points).filter { $0.0.state == "dormant" }.map { hypot($0.1.x - center.x, $0.1.y - center.y) }
        guard !live.isEmpty, !dormant.isEmpty else { return }
        XCTAssertLessThan(live.reduce(0, +) / Double(live.count), dormant.reduce(0, +) / Double(dormant.count), "\(project.raw) keeps dormant sessions at its edge")
    }

    /// Every pair of marks of two different owners whose frames meet, by name.
    static func overlaps(_ marks: [GraphMark], _ world: World) -> [String] {
        var found: [String] = []
        for (index, a) in marks.enumerated() {
            for b in marks[(index + 1)...] where owner(a) != owner(b) {
                guard a.frame.insetBy(dx: 0.5, dy: 0.5).intersects(b.frame.insetBy(dx: 0.5, dy: 0.5)) else { continue }
                found.append("\(describe(a, world)) and \(describe(b, world))")
            }
        }
        return found.sorted()
    }

    static func owner(_ mark: GraphMark) -> String { mark.node?.raw ?? "project " + (mark.project?.raw ?? "") }

    static func describe(_ mark: GraphMark, _ world: World) -> String {
        let name = mark.node.flatMap { world.nodes[$0]?.name } ?? mark.project?.raw ?? "?"
        return "\(name) \(mark.kind)"
    }

    /// The box of everything a project draws: its nodes, their text and its label.
    static func box(of project: ProjectID, _ marks: [GraphMark], _ world: World) -> CGRect? {
        let mine = marks.filter { mark in mark.project == project || mark.node.flatMap { world.nodes[$0]?.project } == project }
        guard let first = mine.first?.frame else { return nil }
        return mine.dropFirst().reduce(first) { $0.union($1.frame) }
    }

    static func centroid(_ points: [CGPoint]) -> CGPoint {
        let count = CGFloat(max(points.count, 1))
        return CGPoint(x: points.map(\.x).reduce(0, +) / count, y: points.map(\.y).reduce(0, +) / count)
    }
}

/// The space of the view that shows a scene, with the origin at the top left, as the card layer sees it.
@MainActor struct ViewSpace {
    let scene: GraphScene

    func point(_ point: CGPoint) -> CGPoint {
        let pose = scene.pose
        return CGPoint(x: (point.x - pose.center.x) * pose.zoom + scene.size.width / 2, y: scene.size.height / 2 - (point.y - pose.center.y) * pose.zoom)
    }

    func rect(_ rect: CGRect) -> CGRect {
        let a = point(CGPoint(x: rect.minX, y: rect.maxY))
        return CGRect(x: a.x, y: a.y, width: rect.width * scene.pose.zoom, height: rect.height * scene.pose.zoom)
    }

    /// A node's center and hit radius, as GraphAnchors gives them.
    func anchor(_ id: NodeID) throws -> NodeAnchor {
        let center = point(try XCTUnwrap(scene.position(of: id)))
        let ring = CGFloat(try XCTUnwrap(scene.drawing(of: id)).radius)
        return NodeAnchor(center: center, radius: max(ring * scene.pose.zoom, Metrics.hitArea / 2))
    }
}
