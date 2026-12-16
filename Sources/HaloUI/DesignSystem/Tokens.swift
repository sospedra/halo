import HaloKit

/// The light and deep tone of a finish, its muted pair for the things a session owns, and its sky field.
public struct FinishTones: Sendable, Hashable {
    public let light: Tone
    public let deep: Tone
    public let skyField: Tone

    /// Muted light is mix(light, #55555C, 0.55).
    public var mutedLight: Tone { light.mix(Tokens.mutedLightBase, Tokens.muteAmount) }
    /// Muted deep is mix(deep, #2A2A2E, 0.55).
    public var mutedDeep: Tone { deep.mix(Tokens.mutedDeepBase, Tokens.muteAmount) }

    /// The pair a subagent, process or artifact wears: the muted tones of its owner.
    public var muted: FinishTones {
        FinishTones(light: mutedLight, deep: mutedDeep, skyField: skyField)
    }

    init(light: UInt32, deep: UInt32, skyField: UInt32) {
        self.light = Tone(hex: light)
        self.deep = Tone(hex: deep)
        self.skyField = Tone(hex: skyField)
    }

    init(light: Tone, deep: Tone, skyField: Tone) {
        self.light = light
        self.deep = deep
        self.skyField = skyField
    }
}

extension Finish {
    /// The tones of the five finishes, from the Color table of the spec.
    public var tones: FinishTones {
        switch self {
        case .sierra: FinishTones(light: 0xBFD7F2, deep: 0x4C77B0, skyField: 0x233552)
        case .alpine: FinishTones(light: 0xBEE0B4, deep: 0x3E7A4D, skyField: 0x1E362C)
        case .lavender: FinishTones(light: 0xD9C6F6, deep: 0x6B4FAA, skyField: 0x2F264F)
        case .blush: FinishTones(light: 0xF8CAD8, deep: 0xAE5D7B, skyField: 0x482B3E)
        case .glacier: FinishTones(light: 0xB2EAE3, deep: 0x2C8786, skyField: 0x173B42)
        }
    }
}

/// Every color token of the design system. No view holds a literal color.
public enum Tokens {
    static let mutedLightBase = Tone(hex: 0x55555C)
    static let mutedDeepBase = Tone(hex: 0x2A2A2E)
    static let muteAmount = 0.55

    public enum Sky {
        public static let base = Tone(hex: 0x0A0D18)
        public static let tone = Tone(hex: 0x121730)
    }

    public enum State {
        /// The only spectrum in the app, for the working dot.
        public static let working = [Tone(hex: 0xFF5EDB), Tone(hex: 0x9B6BFF), Tone(hex: 0x4D8DFF), Tone(hex: 0x3DE0F0)]
        public static let needsYou = Tone(hex: 0xFF9F0A)
        public static let error = Tone(hex: 0xFF453A)
        public static let idle = Tone(hex: 0x8E8E93)
        /// The dot of a process whose port is open. The spec names no token for it, so it takes the system green of dark mode.
        public static let portOpen = Tone(hex: 0x30D158)
    }

    public enum Text {
        public static let primary = Tone(hex: 0xF5F5F7)
        public static let secondary = Tone(hex: 0xAEAEB2)
        /// Dormant names. Never under 13 pt.
        public static let tertiary = Tone(hex: 0x8E8E93)
    }

    public enum Glass {
        public static let tint = Tone(red: 38 / 255, green: 40 / 255, blue: 52 / 255, alpha: 0.5)
        /// Reduce Transparency draws every glass surface in this opaque tone.
        public static let opaque = Tone(hex: 0x1C1E28)
    }

    public static let hairline = Tone.white(0.08)
    public static let accent = Tone(hex: 0x0A84FF)

    public enum Node {
        /// The ring track.
        public static let track = Tone.white(0.07)
        /// The inner edge of a disc.
        public static let innerEdge = Tone.white(0.18)
        /// Activity bars, process bars and clock hands.
        public static let mark = Tone.white(0.92)
        public static let connectionFill = Tone(hex: 0x26262C)
        public static let connectionEdge = Tone.white(0.28)
        public static let paper = Tone(hex: 0xF2F2F5)
        /// The text lines printed on the paper card. The spec names no token for them.
        public static let paperInk = Tone(hex: 0xC7C7CC)
        /// The fold of the paper card.
        public static let paperFold = Tone(hex: 0xD1D1D6)
        public static let black = Tone.black
    }

    public enum Line {
        public static let uses = Tone.white(1)
        public static let becomes = Tone.white(1)
    }
}
