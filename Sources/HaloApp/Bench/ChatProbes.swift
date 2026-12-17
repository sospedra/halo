#if HALO_BENCH
import AppKit
import Foundation
import HaloKit
import HaloUI
import SwiftUI

/// The Chat tab on a long session: the time from the tab click to the first rows in pixels.
@MainActor enum ChatProbes {
    typealias Result = BenchProbe.Result

    static let session = "c4a70000-0000-4000-8000-000000000001"
    static let node = NodeID("claude-code/session/\(session)")
    static let runs = 3

    /// The core as the app runs it, on a home folder with one made-up session of 40 MB. Each run opens a new
    /// window on the session's Activity tab, clicks Chat, and waits for the first transcript rows to draw.
    /// The detail also times a new window that opens the inspector on Chat at once, with nothing read before.
    static func open(_ context: BenchProbe.Context) async throws -> [Result] {
        let home = try BenchHome(context.work.appending(path: "home"))
        let file = home.paths.projectsFolders[0].appending(path: "\(BenchHome.project)/\(session).jsonl")
        let shape = try LongSession(session: session).write(to: file)
        let core = try BenchCore(store: context.work.appending(path: "halo.db"), providers: [home.provider()])
        try await core.runtime.start()
        try await Measure.wait(for: "the long session") { await core.isLive() }
        try await Measure.wait(for: "its node") { await core.runtime.world.nodes[node] != nil }
        let read = try await readTime(core)
        var clicks: [Opening] = []
        var opens: [Opening] = []
        for _ in 0..<runs {
            clicks.append(try await openChat(core, from: .activity))
            opens.append(try await openChat(core, from: nil))
        }
        await core.runtime.stop()
        let list = { (values: [Double]) in values.map { String(format: "%.0f", $0) }.joined(separator: ", ") }
        let detail = String(format: "%d MB, %d lines, %d turns. ", shape.bytes / 1_048_576, shape.lines, shape.turns)
            + "Slowest of \(runs) new windows, Activity then a click on Chat: \(list(clicks.map(\.first))) ms, "
            + "main thread held \(list(clicks.map(\.held))) ms at most. "
            + "The inspector opened on Chat: \(list(opens.map(\.first))) ms, held \(list(opens.map(\.held))) ms. "
            + String(format: "Newest page read %.1f ms off the main thread. ", read)
            + "Code colors and older pages settled \(list(clicks.map(\.settled))) ms after the click"
        return [Result(name: "chat-open", value: clicks.map(\.first).max() ?? .nan, detail: detail)]
    }

    /// The provider's read of the newest page alone, off the main thread.
    private static func readTime(_ core: BenchCore) async throws -> Double {
        let start = ContinuousClock.now
        _ = try await core.hub.transcript(node, Page(limit: InspectorMetrics.transcriptPage))
        return Measure.milliseconds(ContinuousClock.now - start)
    }

    /// One open: when the first rows were drawn, when the pixels settled, and the longest the main thread was held.
    struct Opening {
        let first: Double
        let settled: Double
        let held: Double
    }

    /// A new window. With a tab to start from, the inspector shows that tab and the clock starts at the click
    /// on Chat. With none, the inspector is closed and the clock starts as it opens on the session.
    private static func openChat(_ core: BenchCore, from tab: InspectorTab?) async throws -> Opening {
        let controller = InspectorController(hub: core.hub)
        let following = Task { await controller.run() }
        defer { following.cancel() }
        try await Measure.wait(for: "the window's World") { controller.world.nodes[node] != nil }
        let size = CGSize(width: InspectorMetrics.widthRange.upperBound, height: GraphProbes.board.height)
        let host = NSHostingView(rootView: InspectorPanel(controller: controller).frame(height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        if let tab { controller.open(node, tab: tab) }
        await controller.settle()
        host.layoutSubtreeIfNeeded()
        let pulse = Pulse()
        var frames = ChatFrames()
        controller.open(node, tab: .chat)
        try await Measure.wait(for: "the first rows", limit: .seconds(120)) {
            try? await Task.sleep(for: .milliseconds(1))
            return frames.add { ChatFrame(of: host, pulse) }
        }
        return Opening(first: frames.first, settled: frames.settled, held: pulse.stop())
    }
}

/// One frame of the window: layout, then the transcript drawn into a bitmap, as a display pass draws what
/// changed. A list with no rows on screen has nothing to draw.
@MainActor private struct ChatFrame {
    let rows: Int
    let pixels: Int

    /// The drawing is the probe's own work, so the pulse does not count it.
    init(of host: NSView, _ pulse: Pulse) {
        host.layoutSubtreeIfNeeded()
        let table = Self.table(in: host)
        rows = table.map(Self.rowsOnScreen) ?? 0
        pixels = rows > 0 ? pulse.skipping { table?.enclosingScrollView.map(Self.draw) ?? 0 } : 0
    }

    private static func rowsOnScreen(_ table: NSTableView) -> Int {
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else { return 0 }
        return (visible.location..<(visible.location + visible.length))
            .filter { table.view(atColumn: 0, row: $0, makeIfNecessary: false) != nil }.count
    }

    private static func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { table(in: $0) }.first
    }

    /// Draws the view and returns a hash of its pixels.
    private static func draw(_ view: NSView) -> Int {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.bitmapData else { return 0 }
        let words = UnsafeRawBufferPointer(start: data, count: bitmap.bytesPerRow * bitmap.pixelsHigh).bindMemory(to: UInt64.self)
        return Int(truncatingIfNeeded: words.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ $1) &* 1_099_511_628_211 })
    }
}

/// The frames since the click. The first rows are on screen at the end of the first frame that draws rows.
/// The pixels settle at the first frame that the next one repeats: code colors and older pages come later.
@MainActor private struct ChatFrames {
    private let start = ContinuousClock.now
    private var last: ChatFrame?
    private(set) var first = Double.nan
    private(set) var settled = Double.nan
    private var lastAt = 0.0

    /// Draws one more frame. True once a frame with rows repeats the one before.
    mutating func add(_ draw: () -> ChatFrame) -> Bool {
        let frame = draw()
        let at = Measure.milliseconds(ContinuousClock.now - start)
        defer {
            last = frame
            lastAt = at
        }
        if frame.rows > 0, first.isNaN { first = at }
        guard let last, frame.rows > 0, last.rows == frame.rows, last.pixels == frame.pixels else { return false }
        settled = lastAt
        return true
    }
}

/// A 1 ms tick on the main thread. The longest gap between two ticks is the longest the main thread was held.
@MainActor final class Pulse {
    private let timer: DispatchSourceTimer
    private var last = ContinuousClock.now
    private var longest = 0.0

    init() {
        timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(1))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.tick() } }
        timer.resume()
    }

    private func tick() {
        let now = ContinuousClock.now
        longest = max(longest, Measure.milliseconds(now - last))
        last = now
    }

    /// Runs work that the pulse does not count.
    func skipping<Value>(_ work: () -> Value) -> Value {
        tick()
        defer { last = ContinuousClock.now }
        return work()
    }

    /// Stops the tick. Returns the longest gap in milliseconds.
    func stop() -> Double {
        tick()
        timer.cancel()
        return longest
    }
}
#endif
