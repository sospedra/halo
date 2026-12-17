import Foundation
import HaloKit

/// Which sessions and owned things the graph shows: § Settings › Sessions.
public struct GraphFilter: Sendable, Equatable {
    public enum Processes: String, Sendable, Equatable { case all, listening, none }

    /// A dormant session leaves the graph this long after it went dormant. Zero never shows one: old sessions
    /// show in History. Nil keeps it always.
    public var dormantFor: TimeInterval? = 0
    public var processes = Processes.listening
    public var connections = true
    /// Artifacts "none": no artifact draws, also one made before the setting changed.
    public var artifacts = true

    public init() {}

    static let dormantSpans: [String: TimeInterval?] = ["never": 0, "1h": 3600, "24h": 24 * 3600, "7d": 7 * 24 * 3600, "always": nil]

    /// The one place where the nodes a person hid from Halo leave the graph. The World does not carry its
    /// hidden set on this branch yet: once it does, this reads it for the node and for its project.
    static func isHidden(_ node: Node, in world: World) -> Bool { false }

    /// True when the node stays off the graph.
    func hides(_ node: Node, _ look: NodeLook, now: Date) -> Bool {
        switch node.kind {
        case .session, .teammate: return isOld(node, look, now)
        case .process: return processes == .none || (processes == .listening && node.facts.ports.isEmpty)
        case .connection: return !connections
        case .artifact: return !artifacts
        case .subagent: return false
        }
    }

    private func isOld(_ node: Node, _ look: NodeLook, _ now: Date) -> Bool {
        guard look == .dormant, let dormantFor else { return false }
        return now.timeIntervalSince(node.since) >= dormantFor
    }
}

/// The cost a caption shows: what the session spent today, over its life, or with every session it came from.
public enum CostScope: String, Sendable, Equatable { case today, session, all }

/// The keys of the settings the graph and the sky read besides AppearanceSettings, with their defaults.
public enum GraphSettings {
    public static let background = "appearance.background"
    public static let glow = "appearance.glow"
    public static let grain = "appearance.grain"
    public static let lineWeight = "appearance.lineWeight"
    public static let showCost = "usage.showCost"
    public static let costFor = "usage.costFor"
    public static let currency = "usage.currency"
    public static let countdown = "usage.countdown"
    public static let dormantFor = "sessions.dormantFor"
    public static let processes = "sessions.processes"
    public static let connections = "sessions.connections"
    public static let artifacts = "sessions.artifacts"
    public static let performanceOverlay = "advanced.performanceOverlay"

    /// The slider values at which the sky and the glow draw as § Design system specifies.
    public static let glowDefault = 0.45
    public static let grainDefault = 0.3
    /// Version 1 knows one currency.
    static let symbols = ["USD": "$"]

    static func symbol(of code: String) -> String { symbols[code] ?? code + " " }
}

extension GraphOptions {
    /// The options with the graph's settings of Appearance, Usage & Cost, Sessions and Advanced. A key the World lacks keeps its value.
    public func reading(_ settings: [String: SettingValue]) -> GraphOptions {
        var next = self
        let read = SettingValues(settings)
        next.plainSky = read.text(GraphSettings.background).map { $0 == "plain" } ?? plainSky
        next.glow = read.number(GraphSettings.glow) ?? glow
        next.lineWeight = read.flag(GraphSettings.lineWeight) ?? lineWeight
        next.showCost = read.flag(GraphSettings.showCost) ?? showCost
        next.costFor = read.text(GraphSettings.costFor).flatMap(CostScope.init(rawValue:)) ?? costFor
        next.currency = read.text(GraphSettings.currency).map(GraphSettings.symbol(of:)) ?? currency
        next.countdown = read.flag(GraphSettings.countdown) ?? countdown
        next.performanceOverlay = read.flag(GraphSettings.performanceOverlay) ?? performanceOverlay
        next.shown = shown.reading(read)
        return next
    }

    /// Glow scales every node glow: the default draws the opacities of § Session node.
    var glowGain: Double { max(0, glow) / GraphSettings.glowDefault }
}

extension GraphFilter {
    func reading(_ read: SettingValues) -> GraphFilter {
        var next = self
        if let span = read.text(GraphSettings.dormantFor).flatMap({ Self.dormantSpans[$0] }) { next.dormantFor = span }
        next.processes = read.text(GraphSettings.processes).flatMap(Processes.init(rawValue:)) ?? processes
        next.connections = read.flag(GraphSettings.connections) ?? connections
        next.artifacts = read.text(GraphSettings.artifacts).map { $0 != "none" } ?? artifacts
        return next
    }
}

/// The back of the window: the mesh or a plain sky, and the grain over it.
public struct SkyLook: Sendable, Equatable {
    /// Background "plain": the sky draws flat in sky.base, with no color fields.
    public var plain = false
    /// The opacity of the grain. The default setting gives the 7.5% of § Sky.
    public var grain = SkyMetrics.grainOpacity

    public init() {}

    public init(settings: [String: SettingValue]) {
        let read = SettingValues(settings)
        plain = read.text(GraphSettings.background) == "plain"
        grain = (read.number(GraphSettings.grain) ?? GraphSettings.grainDefault) / GraphSettings.grainDefault * SkyMetrics.grainOpacity
    }
}

/// Typed reads of the settings table. A value of another type reads as absent.
struct SettingValues {
    let settings: [String: SettingValue]

    init(_ settings: [String: SettingValue]) { self.settings = settings }

    func flag(_ key: String) -> Bool? {
        if case .bool(let on)? = settings[key] { on } else { nil }
    }

    func number(_ key: String) -> Double? {
        if case .number(let value)? = settings[key] { value } else { nil }
    }

    func text(_ key: String) -> String? {
        if case .text(let value)? = settings[key] { value } else { nil }
    }
}
