import AppKit
import HaloKit
import SwiftUI

/// The transcript, oldest at the top. An NSTableView scrolls rows of different heights smoothly; each row is
/// SwiftUI, and Textual renders the Markdown. A scroll near the top asks for the pages before.
struct TranscriptList: NSViewRepresentable {
    let rows: [TranscriptItem]
    let names: [NodeID: String]
    let loadOlder: () -> Void
    @Environment(\.haloTextSize) private var textSize

    func makeCoordinator() -> TranscriptTable { TranscriptTable() }

    func makeNSView(context: Context) -> NSScrollView { context.coordinator.scroll }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.loadOlder = loadOlder
        context.coordinator.setTextSize(textSize)
        context.coordinator.show(rows, names: names)
    }
}

/// The scroll view of the transcript. It tells the table when AppKit lays it out.
final class TranscriptScroll: NSScrollView {
    var onLayout: () -> Void = {}

    override func layout() {
        super.layout()
        onLayout()
    }
}

/// The table of the transcript, its data source and its delegate.
///
/// A row's height is the height its SwiftUI view needs at the width of the table. Measuring one means laying
/// out its Markdown, so the table measures the rows on screen and gives the others an estimate. Once those
/// are drawn it measures the rows half a screen away, so a row has its true height before it scrolls in.
/// A row whose words change height later reports it. After each change the list stays at its bottom, or at
/// the row the person reads.
///
/// Every change waits for the layout of the scroll view. SwiftUI hands over rows in the middle of its own
/// update, and a row measured there has no Markdown yet: Textual parses in an action that SwiftUI holds back
/// until the update ends. AppKit lays out the scroll view after that update, and before it draws.
@MainActor final class TranscriptTable: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    typealias Cell = NSHostingView<TranscriptRow>

    static let column = NSUserInterfaceItemIdentifier("transcript")

    let scroll = TranscriptScroll()
    var loadOlder: () -> Void = {}

    private let table = NSTableView()
    /// Where a new row view waits, in the window, until the table takes it. A view lays out its words for
    /// the window it is in, so a view measured outside a window would lay them out again once it shows.
    private let stage = NSView()
    private var rows: [TranscriptItem] = []
    private var positions: [String: Int] = [:]
    private var names: [NodeID: String] = [:]
    private var look = RowLook()
    private var heights = RowHeights()
    private var cells: [String: Cell] = [:]
    /// What the next layout takes in: new rows, a new look, and heights that rows reported.
    private var waiting = Waiting()
    /// The list stays at its bottom until the person scrolls up, so a new message comes into view.
    private var following = true
    /// True while the table moves the list itself. A scroll then is not the person's.
    private var arranging = false
    /// The size of the screen of the list at the last layout. A scroll keeps it, a resize changes it.
    private var screen = CGSize.zero

    private struct Waiting {
        var rows: [TranscriptItem]?
        var textSize: CGFloat?
        var heights: [String: CGFloat] = [:]
        /// The next layout also measures the rows half a screen away.
        var ahead = false
    }

    override init() {
        super.init()
        table.addTableColumn(NSTableColumn(identifier: Self.column))
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.intercellSpacing = NSSize(width: 0, height: InspectorMetrics.gap)
        table.allowsColumnResizing = false
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Transcript")
        scroll.documentView = table
        stage.isHidden = true
        scroll.addSubview(stage)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.onLayout = { [weak self] in self?.arrange() }
        overlayScroller()
        observe(scroll.contentView)
    }

    /// A scroller beside the rows would change their width each time it shows or hides, and every row would
    /// wrap again. The scroller lies over the rows, also when the Mac prefers scrollers that take room.
    @objc private func overlayScroller() {
        scroll.scrollerStyle = .overlay
    }

    private func observe(_ clip: NSClipView) {
        clip.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
        center.addObserver(self, selector: #selector(overlayScroller), name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    }

    // MARK: - What SwiftUI hands over

    /// The rows to show, taken in at the next layout.
    func show(_ next: [TranscriptItem], names: [NodeID: String]) {
        if names != self.names {
            self.names = names
            redrawPeers()
        }
        guard next != waiting.rows ?? rows else { return }
        waiting.rows = next
        scroll.needsLayout = true
    }

    /// The text size of the window. Every row wraps again at a new size.
    func setTextSize(_ size: CGFloat) {
        guard size != waiting.textSize ?? look.textSize else { return }
        waiting.textSize = size
        scroll.needsLayout = true
    }

    private func redrawPeers() {
        for (id, cell) in cells where cell.rootView.item.role == .peer {
            guard let row = positions[id] else { continue }
            cell.rootView = makeRow(rows[row])
        }
    }

    // MARK: - Layout

    /// One layout of the list: the new look, the new rows, the reported heights, then the true height of
    /// every row on screen. The rows half a screen away wait for the layout after this one is drawn.
    private func arrange() {
        guard !arranging, scroll.contentView.frame.width > 0 else { return }
        arranging = true
        defer { arranging = false }
        takeLook()
        takeRows()
        takeHeights()
        settle(waiting.ahead ? reach : scroll.contentView.bounds)
        waiting.ahead = false
        dropFarCells()
        askForOlder()
        lookAhead()
    }

    /// Asks for one more layout, on the next turn of the main loop, when a row half a screen away has no true height.
    private func lookAhead() {
        guard !unmeasured(in: reach).isEmpty else { return }
        Task { @MainActor [weak self] in
            self?.waiting.ahead = true
            self?.scroll.needsLayout = true
        }
    }

    /// A new width or text size outdates every height. A new height of the screen alone moves the list only.
    private func takeLook() {
        let size = scroll.contentView.frame.size
        let next = RowLook(width: max(size.width, InspectorMetrics.minimumRowWidth), textSize: waiting.textSize ?? look.textSize)
        let resized = size != screen
        screen = size
        waiting.textSize = nil
        if next != look {
            look = next
            table.tableColumns.first?.width = next.width
            heights.outdate()
            keepPlace { table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count)) }
        } else if resized {
            keepPlace {}
        }
    }

    /// Rows added at either end go in beside the rows on screen, which keep their views.
    private func takeRows() {
        guard let next = waiting.rows else { return }
        waiting.rows = nil
        let change = RowChange(from: rows, to: next)
        keepPlace {
            rows = next
            positions = Dictionary(next.enumerated().map { ($1.id, $0) }) { first, _ in first }
            apply(change)
        }
    }

    private func apply(_ change: RowChange) {
        switch change {
        case .appended(let count): table.insertRows(at: IndexSet(integersIn: (rows.count - count)..<rows.count))
        case .prepended(let count): table.insertRows(at: IndexSet(integersIn: 0..<count))
        case .replaced:
            let ids = Set(positions.keys)
            heights.keep(ids)
            keepCells { id, _ in ids.contains(id) }
            table.reloadData()
        }
    }

    /// The heights rows reported since the last layout, such as after an image loads.
    private func takeHeights() {
        let changed = waiting.heights.filter { positions[$0.key] != nil && heights.measured($0.key) != $0.value }
        waiting.heights.removeAll()
        guard !changed.isEmpty else { return }
        keepPlace {
            for (id, height) in changed { heights.set(height, for: id) }
            table.noteHeightOfRows(withIndexesChanged: IndexSet(changed.keys.compactMap { positions[$0] }))
        }
    }

    /// Gives every row in a part of the list its true height. A pass can bring other rows into that part,
    /// so it repeats until none is left.
    private func settle(_ part: @autoclosure () -> NSRect) {
        for _ in 0..<InspectorMetrics.transcriptSettlePasses {
            let rows = unmeasured(in: part())
            guard !rows.isEmpty else { return }
            keepPlace {
                for row in rows { heights.set(measure(row), for: self.rows[row].id) }
                table.noteHeightOfRows(withIndexesChanged: IndexSet(rows))
            }
        }
    }

    private func unmeasured(in part: NSRect) -> [Int] {
        let range = table.rows(in: part)
        return (range.location..<(range.location + range.length)).filter { heights.measured(rows[$0].id) == nil }
    }

    /// The screen and half a screen above and below it.
    private var reach: NSRect {
        let screen = scroll.contentView.bounds
        return screen.insetBy(dx: 0, dy: -screen.height / 2)
    }

    /// Past its limit the table keeps the views of the rows in reach and of the rows on screen.
    private func dropFarCells() {
        guard cells.count > InspectorMetrics.transcriptCells else { return }
        let range = table.rows(in: reach)
        let near = Set(rows[range.location..<(range.location + range.length)].map(\.id))
        keepCells { id, cell in near.contains(id) || cell.superview !== stage }
    }

    /// Drops the row views that fail the test. One that still waits on the stage leaves it.
    private func keepCells(_ keeps: (String, Cell) -> Bool) {
        for (id, cell) in cells where !keeps(id, cell) {
            if cell.superview === stage { cell.removeFromSuperview() }
            cells[id] = nil
        }
    }

    // MARK: - Rows

    private func makeRow(_ item: TranscriptItem) -> TranscriptRow {
        let id = item.id
        return TranscriptRow(item: item, from: item.from.flatMap { names[$0] }, look: look) { [weak self] height in
            self?.noted(height, of: id)
        }
    }

    /// The view of a row, at the look of the table now. A row keeps its view while it is near the screen.
    private func cell(_ row: Int) -> Cell {
        let item = rows[row]
        if let cell = cells[item.id] {
            if cell.rootView.look != look { cell.rootView = makeRow(item) }
            return cell
        }
        let cell = Cell(rootView: makeRow(item))
        cell.clipsToBounds = true
        cells[item.id] = cell
        stage.addSubview(cell)
        return cell
    }

    /// Lays the row out at the width of the table. Textual parses its Markdown during that layout.
    private func measure(_ row: Int) -> CGFloat {
        let cell = cell(row)
        cell.layoutSubtreeIfNeeded()
        return Self.whole(cell.fittingSize.height)
    }

    private static func whole(_ height: CGFloat) -> CGFloat {
        max(height.rounded(.up), 1)
    }

    /// A row reports the height of its words after each layout, and the last report counts. One that differs
    /// from the measured height goes to the table at the next layout.
    private func noted(_ height: CGFloat, of id: String) {
        guard cells[id]?.rootView.look == look else { return }
        let settled = heights.measured(id) == Self.whole(height)
        waiting.heights[id] = settled ? nil : Self.whole(height)
        if !settled { scroll.needsLayout = true }
    }

    // MARK: - Place

    /// The first row on screen and how far the screen's top is into it.
    private struct Place {
        let id: String
        let offset: CGFloat
    }

    /// Runs a change of rows or of heights with no animation, then puts the list back where it was:
    /// at its bottom while it follows, else at the row the person reads.
    private func keepPlace(_ change: () -> Void) {
        let place = following ? nil : place()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            change()
        }
        table.tile()
        let top = place.flatMap { place in positions[place.id].map { table.rect(ofRow: $0).minY + place.offset } }
        scrollTo(top ?? .greatestFiniteMagnitude)
    }

    private func place() -> Place? {
        let top = scroll.contentView.bounds.minY
        let row = table.row(at: NSPoint(x: 0, y: top))
        guard rows.indices.contains(row) else { return nil }
        return Place(id: rows[row].id, offset: top - table.rect(ofRow: row).minY)
    }

    /// Scrolls so the screen's top is at `top`, held inside the list. A top past the end is the bottom.
    private func scrollTo(_ top: CGFloat) {
        let clip = scroll.contentView
        let held = max(min(top, table.frame.height - clip.bounds.height), 0)
        guard held != clip.bounds.minY else { return }
        clip.scroll(to: NSPoint(x: 0, y: held))
        scroll.reflectScrolledClipView(clip)
    }

    private var atBottom: Bool {
        scroll.contentView.bounds.maxY >= table.frame.height - InspectorMetrics.padding
    }

    /// The person scrolled. The rows that came into reach get their true height at the layout that follows.
    @objc private func scrolled() {
        guard !arranging, scroll.contentView.bounds.size == screen else { return }
        following = atBottom
        scroll.needsLayout = true
    }

    /// The pages before, once the screen's top is within one screen of the first row.
    private func askForOlder() {
        let screen = scroll.contentView.bounds
        guard !rows.isEmpty, screen.minY <= screen.height else { return }
        loadOlder()
    }

    // MARK: - NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? { cell(row) }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        heights.height(of: rows[row], width: look.width)
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
}
