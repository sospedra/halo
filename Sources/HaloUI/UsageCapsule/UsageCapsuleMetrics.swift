import SwiftUI

/// The geometry of the usage capsule. These constants belong in DesignSystem, where the integrator moves them.
public enum UsageCapsuleMetrics {
    /// The ring gauge of the 5-hour window: its diameter and its line width.
    public static let gauge: CGFloat = 28
    public static let gaugeLine: CGFloat = 3
    /// The pace tick crosses the gauge ring this far past each side.
    public static let paceTick: CGFloat = 2
    /// The week bar: its width and its height.
    public static let weekBar = CGSize(width: 110, height: 3)
    /// Space between the parts, and inside the capsule.
    public static let spacing: CGFloat = 14
    public static let lineSpacing: CGFloat = 2
    public static let padding = (horizontal: CGFloat(16), vertical: CGFloat(10))
    /// The hairline between two parts.
    public static let divider = CGSize(width: 0.5, height: 30)
}
