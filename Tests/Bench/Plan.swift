import Foundation

/// What one run of Bench measures. `--only <key,key>` keeps the named budgets, the probes that measure them,
/// and the bundle only when one of them needs it. Without it, Bench measures every budget.
struct Plan {
    struct UnknownKeys: Error, CustomStringConvertible {
        let keys: [String]
        var description: String { keys.isEmpty ? "--only needs a budget key" : "--only names no budget: \(keys.joined(separator: ", "))" }
    }

    static let bundleKeys: Set<String> = ["bundle-size"]

    let budgets: [Budget]
    let probes: [Probe]

    var keys: Set<String> { Set(budgets.map(\.key)) }
    var launches: Bool { !keys.isDisjoint(with: AppLaunch.keys) }
    var needsBundle: Bool { launches || !keys.isDisjoint(with: Self.bundleKeys) }

    init(arguments: [String]) throws {
        guard let chosen = Self.only(in: arguments) else {
            budgets = Budget.all
            probes = Probe.all
            return
        }
        let unknown = chosen.filter { key in !Budget.all.contains { $0.key == key } }
        guard unknown.isEmpty, !chosen.isEmpty else { throw UnknownKeys(keys: unknown) }
        budgets = Budget.all.filter { chosen.contains($0.key) }
        probes = Probe.all.filter { !Set($0.keys).isDisjoint(with: chosen) }
    }

    /// The keys after `--only`, split at each comma. Nil without the flag.
    static func only(in arguments: [String]) -> [String]? {
        guard let flag = arguments.firstIndex(of: "--only") else { return nil }
        let value = arguments.indices.contains(flag + 1) ? arguments[flag + 1] : ""
        return value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
