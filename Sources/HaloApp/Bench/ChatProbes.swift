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
    /// window on the Activity tab, clicks Chat, and waits for the first transcript rows to draw.
    static func open(_ context: BenchProbe.Context) async throws -> [Result] {
        let home = try BenchHome(context.work.appending(path: "home"))
        let file = home.paths.projectsFolders[0].appending(path: "\(BenchHome.project)/\(session).jsonl")
        let shape = try LongSession(session: session).write(to: file)
        let core = try BenchCore(store: context.work.appending(path: "halo.db"), providers: [home.provider()])
        try await core.runtime.start()
        try await Measure.wait(for: "the long session") { await core.isLive() }
        try await Measure.wait(for: "its node") { await core.runtime.world.nodes[node] != nil }
        let read = try await readTime(core)
        var opens: [Opening] = []
        for _ in 0..<runs { opens.append(try await openChat(core)) }
        await core.runtime.stop()
        let slowest = opens.map(\.milliseconds).max() ?? .nan
        let stall = opens.map(\.stall).max() ?? .nan
        let detail = String(format: "%d MB, %d lines, %d turns. ", shape.bytes / 1_048_576, shape.lines, shape.turns)
            + "Slowest of \(runs) cold windows: " + opens.map { String(format: "%.0f", $0.milliseconds) }.joined(separator: ", ")
            + String(format: " ms, %d rows drawn. Newest page read %.1f ms. Longest main thread stall %.0f ms", opens.last?.rows ?? 0, read, stall)
        return [Result(name: "chat-open", value: slowest, detail: detail)]
    }

    /// The provider's read of the newest page alone, off the main thread.
    private static func readTime(_ core: BenchCore) async throws -> Double {
        let start = ContinuousClock.now
        _ = try await core.hub.transcript(node, Page(limit: InspectorMetrics.transcriptPage))
        return Measure.milliseconds(ContinuousClock.now - start)
    }

    struct Opening {
        let milliseconds: Double
        let stall: Double
        let rows: Int
    }

    private static func openChat(_ core: BenchCore) async throws -> Opening {
        let controller = InspectorController(hub: core.hub)
        let following = Task { await controller.run() }
        defer { following.cancel() }
        try await Measure.wait(for: "the window's World") { controller.world.nodes[node] != nil }
        let size = CGSize(width: InspectorMetrics.widthRange.upperBound, height: GraphProbes.board.height)
        let host = NSHostingView(rootView: InspectorPanel(controller: controller).frame(height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        controller.open(node, tab: .activity)
        await controller.settle()
        _ = ChatFrame(of: host)
        let pulse = Pulse()
        var frames = ChatFrames()
        controller.select(.chat)
        try await Measure.wait(for: "the first rows", limit: .seconds(120)) {
            try? await Task.sleep(for: .milliseconds(1))
            return frames.add { ChatFrame(of: host) }
        }
        return Opening(milliseconds: frames.settled, stall: pulse.stop(), rows: frames.last?.rows ?? 0)
    }
}

/// One frame of the window: layout, then every layer into a bitmap, as a display pass does.
@MainActor private struct ChatFrame {
    let rows: Int
    let pixels: Int

    init(of host: NSView) {
        host.layoutSubtreeIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)
        bitmap.map { host.cacheDisplay(in: host.bounds, to: $0) }
        rows = Self.table(in: host).map(Self.drawnRows) ?? 0
        pixels = bitmap.map(Self.hash) ?? 0
    }

    private static func drawnRows(_ table: NSTableView) -> Int {
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else { return 0 }
        return (visible.location..<(visible.location + visible.length))
            .filter { table.view(atColumn: 0, row: $0, makeIfNecessary: false) != nil }.count
    }

    private static func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { table(in: $0) }.first
    }

    private static func hash(_ bitmap: NSBitmapImageRep) -> Int {
        guard let data = bitmap.bitmapData else { return 0 }
        let words = UnsafeRawBufferPointer(start: data, count: bitmap.bytesPerRow * bitmap.pixelsHigh).bindMemory(to: UInt64.self)
        return Int(truncatingIfNeeded: words.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ $1) &* 1_099_511_628_211 })
    }
}

/// The frames since the click. The first rows are on screen at the first frame with rows whose pixels the next
/// frame repeats: Markdown draws one frame after its row, so a frame with rows alone is too early.
@MainActor private struct ChatFrames {
    private let start = ContinuousClock.now
    private(set) var last: ChatFrame?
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

    /// Stops the tick. Returns the longest gap in milliseconds.
    func stop() -> Double {
        tick()
        timer.cancel()
        return longest
    }
}
#endif
