import SwiftUI

/// Sizes of the toolbar capsules (§ Screens › Toolbar), measured on the Graph board at 1440 by 900.
public enum ToolbarMetrics {
    /// From the window edge to the capsules.
    public static let margin: CGFloat = 18
    public static let height: CGFloat = 34
    public static let spacing: CGFloat = 10
    /// The traffic lights take this much of the title bar, so the app name starts after them.
    public static let titleInset: CGFloat = 78
    public static let paddingX: CGFloat = 14
    public static let segmentPaddingX: CGFloat = 18
    public static let segmentInset: CGFloat = 3
    /// The fill of the selected segment, as an opacity of the primary text color.
    public static let selectedFill = 0.12
    public static let searchWidth: CGFloat = 210
    public static let dot: CGFloat = 6
    public static let iconGap: CGFloat = 8
    /// The hookless banner sits under the top row.
    public static let bannerTop: CGFloat = 64
    public static let emptyMark: CGFloat = 56
    public static let emptyGap: CGFloat = 14
    public static let emptyWidth: CGFloat = 360
}
