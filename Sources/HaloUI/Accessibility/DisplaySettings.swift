import AppKit
import HaloKit

/// The four macOS display settings Halo follows, read at once and again on every change.
public struct SystemDisplay: Sendable, Equatable {
    public var reduceMotion = false
    public var reduceTransparency = false
    public var increaseContrast = false
    public var differentiateWithoutColor = false

    public init() {}

    /// The settings of this Mac now.
    @MainActor public static func current() -> SystemDisplay {
        let workspace = NSWorkspace.shared
        var display = SystemDisplay()
        display.reduceMotion = workspace.accessibilityDisplayShouldReduceMotion
        display.reduceTransparency = workspace.accessibilityDisplayShouldReduceTransparency
        display.increaseContrast = workspace.accessibilityDisplayShouldIncreaseContrast
        display.differentiateWithoutColor = workspace.accessibilityDisplayShouldDifferentiateWithoutColor
        return display
    }
}

/// The keys of the Appearance pane that the graph draws with, and their values.
public enum AppearanceSettings {
    /// "straight" or "curved".
    public static let names = "appearance.names"
    /// Tasks, lines and cost under a name: "hover" or "always".
    public static let details = "appearance.details"
    /// "still" or "lively".
    public static let motion = "appearance.motion"
    /// Show state with symbols, on or off.
    public static let symbols = "appearance.symbols"
    /// 1.0, 1.15 or 1.3.
    public static let textSize = "appearance.textSize"

    static let lines: [String: GraphOptions.SecondLine] = ["always": .always, "hover": .hover, "never": .never]

    /// The Text size setting of a World, as the factor panels scale their text by: 1.0, 1.15 or 1.3.
    public static func textScale(_ settings: [String: SettingValue]) -> CGFloat {
        guard case .number(let size)? = settings[textSize] else { return 1 }
        return GraphOptions.textSize(size)
    }
}

extension GraphOptions {
    /// The options with the system's four display settings.
    public func following(_ display: SystemDisplay) -> GraphOptions {
        var next = self
        next.reduceMotion = display.reduceMotion
        next.reduceTransparency = display.reduceTransparency
        next.increaseContrast = display.increaseContrast
        next.differentiateWithoutColor = display.differentiateWithoutColor
        return next
    }

    /// The options with the Appearance settings the World holds. A key the World lacks keeps its value.
    public func applying(_ settings: [String: SettingValue]) -> GraphOptions {
        var next = self
        if case .text(let value)? = settings[AppearanceSettings.names] { next.curvedNames = value != "straight" }
        if case .text(let value)? = settings[AppearanceSettings.details] { next.secondLine = AppearanceSettings.lines[value] ?? secondLine }
        if case .text(let value)? = settings[AppearanceSettings.motion] { next.motion = LayoutMotion(rawValue: value) ?? motion }
        if case .bool(let on)? = settings[AppearanceSettings.symbols] { next.stateSymbols = on }
        if case .number(let size)? = settings[AppearanceSettings.textSize] { next.textSize = Self.textSize(size) }
        return next.reading(settings)
    }

    /// The nearest of the three text sizes.
    static func textSize(_ value: Double) -> CGFloat {
        TypeScale.textSizes.min { abs($0 - value) < abs($1 - value) } ?? 1
    }

    /// State symbols show by setting, or always with Differentiate Without Color.
    public var showsSymbols: Bool { stateSymbols || differentiateWithoutColor }

    /// The sky draws flat in sky.base, with no color fields.
    public var flatSky: Bool { reduceTransparency || increaseContrast || plainSky }
}
