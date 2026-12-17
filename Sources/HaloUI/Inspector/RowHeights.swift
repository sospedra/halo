import Foundation
import HaloKit

/// The heights of the transcript rows. A row on screen has its true height, measured at the width of the
/// table. A row that never came on screen has an estimate, so opening a long transcript lays out a few rows.
struct RowHeights {
    private var measured: [String: CGFloat] = [:]
    private var outdated: [String: CGFloat] = [:]

    /// The true height of a row at the look of the table now, when it was measured.
    func measured(_ id: String) -> CGFloat? {
        measured[id]
    }

    mutating func set(_ height: CGFloat, for id: String) {
        measured[id] = height
    }

    /// The table changed its width or its text size: every height is now only an estimate.
    mutating func outdate() {
        outdated.merge(measured) { _, new in new }
        measured.removeAll()
    }

    /// Forgets the rows the table no longer has.
    mutating func keep(_ ids: Set<String>) {
        measured = measured.filter { ids.contains($0.key) }
        outdated = outdated.filter { ids.contains($0.key) }
    }

    func height(of item: TranscriptItem, width: CGFloat) -> CGFloat {
        measured[item.id] ?? outdated[item.id] ?? Self.estimate(item, width: width)
    }

    /// A guess from the length of the text: its lines, each as wide as the table.
    static func estimate(_ item: TranscriptItem, width: CGFloat) -> CGFloat {
        guard !ChatRowKind(item).isOneLine else { return InspectorMetrics.rowLine }
        let perLine = max(Int((width - 2 * InspectorMetrics.padding) / InspectorMetrics.rowCharacter), 1)
        let lines = item.text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            .reduce(0) { $0 + 1 + $1.count / perLine }
        return CGFloat(lines) * InspectorMetrics.rowLine
    }
}

/// How a new list of rows differs from the one the table shows.
enum RowChange: Equatable {
    case appended(Int)
    case prepended(Int)
    case replaced

    init(from old: [TranscriptItem], to new: [TranscriptItem]) {
        let grew = new.count - old.count
        guard grew > 0, !old.isEmpty else {
            self = .replaced
            return
        }
        if new.prefix(old.count).elementsEqual(old) {
            self = .appended(grew)
        } else if new.suffix(old.count).elementsEqual(old) {
            self = .prepended(grew)
        } else {
            self = .replaced
        }
    }
}
