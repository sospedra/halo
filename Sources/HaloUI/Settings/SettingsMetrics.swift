import SwiftUI

/// Sizes of the Settings window, measured on the Settings board at 1440 by 900.
public enum SettingsMetrics {
    public static let window = CGSize(width: 760, height: 620)
    public static let sidebarWidth: CGFloat = 200
    /// The colored tile behind a pane's symbol in the sidebar.
    public static let icon: CGFloat = 20
    public static let iconRadius: CGFloat = 5
    public static let sliderWidth: CGFloat = 180
    public static let numberWidth: CGFloat = 90
    public static let patternsHeight: CGFloat = 80
    public static let recorderWidth: CGFloat = 64
    public static let recorderSpacing: CGFloat = 6
    /// The search field sits this far in from the sidebar's edges.
    public static let searchInset: CGFloat = 10
    /// The hours the daily summary can go out at.
    public static let summaryHours = 0..<24
}
