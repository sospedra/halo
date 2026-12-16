import Foundation

/// One line of a unified diff.
public struct DiffLine: Sendable, Hashable {
    public enum Kind: Sendable, Hashable { case context, added, removed, gap }
    public var kind: Kind
    public var text: String

    public init(_ kind: Kind, _ text: String) {
        self.kind = kind
        self.text = text
    }

    /// The line as a unified diff prints it.
    public var printed: String {
        switch kind {
        case .context: " " + text
        case .added: "+" + text
        case .removed: "-" + text
        case .gap: "@@"
        }
    }
}

/// A line diff of two texts, as unified diff hunks with three lines of context.
/// A tool input holds only the changed region, so a hunk has no line numbers.
public enum UnifiedDiff {
    static let context = 3
    /// Past this many lines on a side, the diff is every old line removed, then every new line added.
    static let limit = 2_000

    public static func lines(old: String, new: String) -> [DiffLine] {
        hunks(script(split(old), split(new)))
    }

    /// Every line of a text, added.
    public static func added(_ text: String) -> [DiffLine] {
        split(text).map { DiffLine(.added, $0) }
    }

    static func split(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.components(separatedBy: "\n")
        if text.hasSuffix("\n") { lines.removeLast() }
        return lines
    }

    /// The edit script: every line of both texts, in order, as context, removed or added.
    static func script(_ old: [String], _ new: [String]) -> [DiffLine] {
        guard old.count <= limit, new.count <= limit else {
            return old.map { DiffLine(.removed, $0) } + new.map { DiffLine(.added, $0) }
        }
        let walk = Walk(old: old, new: new, table: suffixTable(old, new))
        var result: [DiffLine] = []
        var (i, j) = (0, 0)
        while i < old.count || j < new.count {
            let step = walk.next(i, j)
            result.append(step)
            if step.kind != .added { i += 1 }
            if step.kind != .removed { j += 1 }
        }
        return result
    }

    /// The two texts with their table: each step keeps a common line, or removes or adds the line the table favors.
    struct Walk {
        let old: [String]
        let new: [String]
        let table: LCSTable

        func next(_ i: Int, _ j: Int) -> DiffLine {
            if i < old.count, j < new.count, old[i] == new[j] { return DiffLine(.context, old[i]) }
            if i < old.count, j == new.count || table[i + 1, j] >= table[i, j + 1] { return DiffLine(.removed, old[i]) }
            return DiffLine(.added, new[j])
        }
    }

    /// The length of the longest common subsequence of every pair of suffixes.
    static func suffixTable(_ old: [String], _ new: [String]) -> LCSTable {
        var table = LCSTable(rows: old.count + 1, columns: new.count + 1)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: new.count - 1, through: 0, by: -1) {
                table[i, j] = old[i] == new[j] ? table[i + 1, j + 1] + 1 : max(table[i + 1, j], table[i, j + 1])
            }
        }
        return table
    }

    /// Keeps each change with up to three lines of context around it. A gap line marks the lines left out.
    static func hunks(_ script: [DiffLine]) -> [DiffLine] {
        let changed = script.indices.filter { script[$0].kind != .context }
        guard !changed.isEmpty else { return [] }
        let kept = Set(changed.flatMap { max(0, $0 - context)...min(script.count - 1, $0 + context) })
        var result: [DiffLine] = []
        for index in kept.sorted() {
            if let last = result.last, last.kind != .gap, !kept.contains(index - 1) { result.append(DiffLine(.gap, "")) }
            result.append(script[index])
        }
        if let first = kept.min(), first > 0 { result.insert(DiffLine(.gap, ""), at: 0) }
        return result
    }
}

/// A rows by columns table of counts in one flat array.
struct LCSTable {
    private var cells: [Int32]
    private let columns: Int

    init(rows: Int, columns: Int) {
        cells = Array(repeating: 0, count: rows * columns)
        self.columns = columns
    }

    subscript(row: Int, column: Int) -> Int32 {
        get { cells[row * columns + column] }
        set { cells[row * columns + column] = newValue }
    }
}
