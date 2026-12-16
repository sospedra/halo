import Foundation
import HaloKit

/// Dollars per million tokens. Cache writes are the 5-minute writes, the kind Claude Code makes.
public struct ModelPrices: Sendable, Equatable {
    public var input: Decimal
    public var output: Decimal
    public var cacheRead: Decimal
    public var cacheWrite: Decimal

    public init(input: Decimal, output: Decimal, cacheRead: Decimal, cacheWrite: Decimal) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }
}

/// One model of the table: its id, its context window in tokens and its prices.
public struct ModelEntry: Sendable, Equatable {
    public var id: String
    public var window: Int
    public var prices: ModelPrices

    public init(id: String, window: Int, prices: ModelPrices) {
        self.id = id
        self.window = window
        self.prices = prices
    }
}

/// The model table of C8: context windows and prices. It ships with the app and updates with it.
/// A model that the table does not know gets no estimate, so its context and cost are not drawn.
public enum Models {
    static let million = 1_000_000

    /// Prices come as text, "input output cacheRead cacheWrite", so each one is an exact decimal.
    static func entry(_ id: String, _ prices: String, window: Int = million) -> ModelEntry {
        let values = prices.split(separator: " ").map { Decimal(string: String($0)) ?? 0 }
        let price = ModelPrices(input: values[0], output: values[1], cacheRead: values[2], cacheWrite: values[3])
        return ModelEntry(id: id, window: window, prices: price)
    }

    /// First-party API rates, per million tokens: input, output, cache read, cache write.
    public static let table: [ModelEntry] = [
        entry("claude-fable-5-2", "8 40 0.2 10"),
        entry("claude-mythos-5-2", "8 40 0.2 10"),
        entry("claude-fable-5-1", "10 50 0.25 12.5"),
        entry("claude-mythos-5-1", "10 50 0.25 12.5"),
        entry("claude-fable-5", "10 50 1 12.5"),
        entry("claude-mythos-5", "10 50 1 12.5"),
        entry("claude-opus-5-5", "4 20 0.2 5"),
        entry("claude-opus-5", "5 25 0.5 6.25"),
        entry("claude-opus-4-8", "5 25 0.5 6.25"),
        entry("claude-opus-4-7", "5 25 0.5 6.25"),
        entry("claude-opus-4-6", "5 25 0.5 6.25"),
        entry("claude-sonnet-5-5", "2 10 0.1 2.5"),
        entry("claude-sonnet-5", "2 10 0.2 2.5"),
        entry("claude-sonnet-4-6", "3 15 0.3 3.75"),
        entry("claude-haiku-5-5", "0.1 0.5 0.01 0.125"),
        entry("claude-haiku-4-5", "1 5 0.1 1.25", window: 200_000),
    ]

    /// The entry whose id is the longest prefix of the model name, ending at a word boundary.
    /// "claude-opus-5-5[1m]" and "claude-haiku-4-5-20251001" find their entries.
    public static func entry(for model: String) -> ModelEntry? {
        table.filter { matches($0.id, model) }.max { $0.id.count < $1.id.count }
    }

    static func matches(_ id: String, _ model: String) -> Bool {
        guard model.hasPrefix(id) else { return false }
        guard let next = model.dropFirst(id.count).first else { return true }
        return next == "-" || next == "[" || next == "@"
    }

    /// Input and cache tokens of one message over the model's window, from 0 to 1.
    public static func context(of usage: TokenCount, model: String) -> Double? {
        guard let window = entry(for: model)?.window, window > 0 else { return nil }
        let used = usage.input + usage.cacheRead + usage.cacheWrite
        return min(1, Double(used) / Double(window))
    }

    /// What the tokens cost at the model's prices, in US dollars.
    public static func cost(of usage: TokenCount, model: String) -> Decimal? {
        guard let prices = entry(for: model)?.prices else { return nil }
        let parts: [(Int, Decimal)] = [
            (usage.input, prices.input), (usage.output, prices.output),
            (usage.cacheRead, prices.cacheRead), (usage.cacheWrite, prices.cacheWrite),
        ]
        let total = parts.reduce(Decimal(0)) { $0 + Decimal($1.0) * $1.1 }
        return total / Decimal(million)
    }
}
