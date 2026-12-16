import SwiftUI

/// The tone of a panel text. Increase Contrast draws every panel text in white (A6), as the graph draws its captions.
public struct Ink: ShapeStyle {
    public let tone: Tone

    public init(_ tone: Tone) {
        self.tone = tone
    }

    public func resolve(in environment: EnvironmentValues) -> Color {
        Self.tone(tone, contrast: environment.colorSchemeContrast).color
    }

    /// The tone a text draws in at a contrast setting.
    public static func tone(_ tone: Tone, contrast: ColorSchemeContrast) -> Tone {
        contrast == .increased ? .white(1) : tone
    }
}

extension Tone {
    /// This tone as the foreground of a panel text.
    public var ink: Ink { Ink(self) }
}
