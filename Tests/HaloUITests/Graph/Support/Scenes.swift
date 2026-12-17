import Foundation
import HaloFixtures
import HaloKit
import HaloUI

/// Scenes over the fixture worlds, with a fixed clock, as the tests use them.
@MainActor enum Scenes {
    /// The board's window size.
    static let board = CGSize(width: 1440, height: 900)

    static func world(_ name: String) throws -> World {
        let data = try Data(contentsOf: Checkout.fixtures.appending(path: "worlds/\(name).json"))
        return try HaloJSON.decoder().decode(World.self, from: data)
    }

    /// The events of the busy day in the 70 s before a moment, for the activity bars.
    static func recentEvents(before moment: Date) throws -> [Event] {
        let events = try FixtureProvider.load(Checkout.fixtures.appending(path: "logs/busy-day.jsonl"))
        return events.filter { $0.at <= moment && moment.timeIntervalSince($0.at) < 70 }
    }

    static func world(file: String) throws -> World {
        let data = try Data(contentsOf: Checkout.fixtures.appending(path: file))
        return try HaloJSON.decoder().decode(World.self, from: data)
    }

    /// A scene that settled, fitted the window, and settled again at the fitted zoom, as the window shows it
    /// once the stream is quiet. Fitting changes the caption scale, so the layout makes room twice.
    static func fitted(_ world: World, events: [Event] = []) throws -> (GraphScene, Headless) {
        let scene = scene(world)
        scene.record(events)
        guard let headless = Headless(scene: scene) else { throw CocoaError(.featureUnsupported) }
        var time = 0.0
        for _ in 0..<3 {
            scene.layout.settle()
            headless.frame(at: time)
            scene.fit(animated: false)
            time += 1
            headless.frame(at: time)
            time += 1
        }
        scene.layout.settle()
        headless.frame(at: time)
        return (scene, headless)
    }

    /// A scene as the window settles it: 1280 by 800 with the inspector closed. The Worlds of `stream` arrive a
    /// quarter second apart. The layout ticks at 120 Hz beside 60 frames a second, and, as the shell does in fit,
    /// the camera eases to a fit clear of `chrome` one second after nodes came or went, at most once a second,
    /// and the scene holds that fit. The scene is read 10 s in.
    static func appSettled(_ stream: [World], events: [Event] = [], chrome: GraphChrome = GraphChrome()) throws -> (GraphScene, Headless) {
        let scene = GraphScene(size: Metrics.window, looks: ChartLooks(), layout: ForceLayout(runsInBackground: false))
        scene.options = .board
        scene.textureScale = 1
        let frozen = Date(timeIntervalSinceReferenceDate: 0)
        scene.wallClock = { frozen }
        scene.record(events)
        guard let headless = Headless(scene: scene) else { throw CocoaError(.featureUnsupported) }
        let rate = Int(LayoutMetrics.ticksPerSecond)
        var fitAt: Int?
        for tick in 0..<(10 * rate) {
            if tick.isMultiple(of: rate / 4), tick / (rate / 4) < stream.count {
                let next = stream[tick / (rate / 4)]
                if Set(next.nodes.keys) != Set(scene.world.nodes.keys) { fitAt = fitAt ?? tick + rate }
                scene.show(next)
            }
            scene.layout.advance(ticks: 1)
            if tick == fitAt {
                scene.fit(clearOf: chrome)
                fitAt = nil
            }
            if tick.isMultiple(of: 2) { headless.frame(at: Double(tick) / Double(rate)) }
        }
        return (scene, headless)
    }

    /// The Worlds the app shows during the busy-day replay: the log reduced in order, cut in twelve parts.
    static func busyDayStream() throws -> [World] {
        let events = try FixtureProvider.load(Checkout.fixtures.appending(path: "logs/busy-day.jsonl"))
        guard let first = events.first else { return [] }
        var world = World(at: first.at)
        var stream: [World] = []
        let part = max(1, events.count / 12)
        for (index, event) in events.enumerated() {
            world = reduce(world, event).0
            if (index + 1).isMultiple(of: part) || index == events.count - 1 { stream.append(world) }
        }
        return stream
    }

    /// A scene on a World, with a wall clock that stands still, so captions read World.at.
    /// It draws as the boards do unless the test passes other options, such as the ones a new person has.
    static func scene(_ world: World, options: GraphOptions = .board, background: Bool = false) -> GraphScene {
        let scene = GraphScene(size: board, looks: ChartLooks(), layout: ForceLayout(runsInBackground: background))
        scene.textureScale = 1
        let frozen = Date(timeIntervalSinceReferenceDate: 0)
        scene.wallClock = { frozen }
        scene.options = options
        scene.show(world)
        return scene
    }
}

extension GraphOptions {
    /// The graph as the design boards draw it: curved names, every caption line, every process, old sessions
    /// for a day, and lively motion. The options a new person has show less and keep still.
    static var board: GraphOptions {
        var options = GraphOptions()
        options.curvedNames = true
        options.secondLine = .always
        options.motion = .lively
        options.shown.processes = .all
        options.shown.dormantFor = 24 * 3600
        return options
    }
}
