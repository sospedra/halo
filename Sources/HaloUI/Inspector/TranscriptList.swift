import AppKit
import HaloKit
import SwiftUI
import Textual

/// The transcript, oldest at the top. An NSTableView scrolls rows of different heights smoothly; each row is
/// SwiftUI, and Textual renders the Markdown. A scroll to the top asks for the page before.
struct TranscriptList: NSViewRepresentable {
    let items: [TranscriptItem]
    let names: [NodeID: String]
    let loadOlder: () -> Void

    func makeCoordinator() -> TranscriptTable { TranscriptTable() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.addTableColumn(NSTableColumn(identifier: TranscriptTable.column))
        table.headerView = nil
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.intercellSpacing = NSSize(width: 0, height: InspectorMetrics.gap)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.setAccessibilityLabel("Transcript")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        context.coordinator.attach(scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.loadOlder = loadOlder
        context.coordinator.show(items, names: names)
    }
}

/// The data source and delegate of the transcript table. Row heights are measured once per width.
@MainActor final class TranscriptTable: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static let column = NSUserInterfaceItemIdentifier("transcript")
    static let cell = NSUserInterfaceItemIdentifier("transcript.row")

    private(set) var items: [TranscriptItem] = []
    private var names: [NodeID: String] = [:]
    private var heights: [String: CGFloat] = [:]
    private var measuredWidth: CGFloat = 0
    private weak var scroll: NSScrollView?
    var loadOlder: () -> Void = {}

    func attach(_ scroll: NSScrollView) {
        self.scroll = scroll
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView
        )
        scroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll
        )
    }

    /// Shows new rows. A list at its bottom stays at its bottom, so a new message comes into view.
    func show(_ next: [TranscriptItem], names: [NodeID: String]) {
        guard next != items || names != self.names, let table = scroll?.documentView as? NSTableView else { return }
        let followed = atBottom
        let grew = next.count - items.count
        let prepended = grew > 0 && items.first.map { first in next.dropFirst(grew).first?.id == first.id } == true
        let anchor = scroll?.contentView.bounds.origin.y ?? 0
        let oldHeight = table.bounds.height
        items = next
        self.names = names
        table.reloadData()
        if followed, !prepended { table.scrollRowToVisible(items.count - 1) }
        if prepended { scroll?.contentView.scroll(to: NSPoint(x: 0, y: anchor + table.bounds.height - oldHeight)) }
    }

    private var atBottom: Bool {
        guard let scroll, let table = scroll.documentView else { return true }
        return scroll.contentView.bounds.maxY >= table.bounds.height - InspectorMetrics.padding
    }

    @objc private func scrolled() {
        guard let scroll, scroll.contentView.bounds.minY <= 0, !items.isEmpty else { return }
        loadOlder()
    }

    @objc private func resized() {
        guard let table = scroll?.documentView as? NSTableView, table.bounds.width != measuredWidth else { return }
        heights.removeAll()
        table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<items.count))
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let view = (tableView.makeView(withIdentifier: Self.cell, owner: nil) as? NSHostingView<TranscriptRow>)
            ?? NSHostingView(rootView: makeRow(row))
        view.identifier = Self.cell
        view.rootView = makeRow(row)
        return view
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let width = max(tableView.bounds.width, InspectorMetrics.minimumRowWidth)
        if width != measuredWidth {
            heights.removeAll()
            measuredWidth = width
        }
        let item = items[row]
        if let known = heights[item.id] { return known }
        let probe = NSHostingView(rootView: makeRow(row).frame(width: width))
        let height = max(probe.fittingSize.height, 1)
        heights[item.id] = height
        return height
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    private func makeRow(_ index: Int) -> TranscriptRow {
        let item = items[index]
        return TranscriptRow(item: item, from: item.from.flatMap { names[$0] })
    }
}

/// One transcript row: a person's turn, assistant Markdown, a folded tool call, or a message from another session.
struct TranscriptRow: View {
    let item: TranscriptItem
    let from: String?

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, InspectorMetrics.padding)
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var content: some View {
        switch item.role {
        case .user:
            Text(item.text)
                .haloFont(InspectorStyle.body)
                .foregroundStyle(InspectorStyle.primary)
                .padding(InspectorMetrics.gap)
                .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(InspectorStyle.fill))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            StructuredText(markdown: item.text)
                .haloFont(InspectorStyle.body)
                .foregroundStyle(InspectorStyle.primary)
                .textual.textSelection(.enabled)
        case .tool:
            Label {
                Text(item.text).haloFont(InspectorStyle.mono).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(systemName: ActivityLog.symbol(item.tool?.verb ?? .other))
            }
            .foregroundStyle(InspectorStyle.secondary)
        case .peer:
            VStack(alignment: .leading, spacing: InspectorMetrics.tightGap) {
                Text("From " + (from ?? "another session")).haloFont(InspectorStyle.captionStrong).foregroundStyle(InspectorStyle.secondary)
                StructuredText(markdown: item.text).haloFont(InspectorStyle.body).foregroundStyle(InspectorStyle.primary)
            }
            .padding(InspectorMetrics.gap)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).stroke(InspectorStyle.fill))
        }
    }
}
