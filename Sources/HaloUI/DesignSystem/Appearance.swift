import AppKit

/// Halo is dark only in version 1. Every window, panel and offscreen render uses this appearance,
/// so AppKit controls inside SwiftUI never fall back to the light system look.
public enum HaloAppearance {
    public static let name: NSAppearance.Name = .darkAqua

    @MainActor public static var appKit: NSAppearance? { NSAppearance(named: name) }
}
