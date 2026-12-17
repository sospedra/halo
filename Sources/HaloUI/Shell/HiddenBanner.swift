import HaloKit
import SwiftUI

/// A hidden session whose process came back, as its banner names it.
public struct HiddenBannerRow: Identifiable, Sendable, Equatable {
    public let id: NodeID
    public let name: String

    public init(id: NodeID, name: String) {
        self.id = id
        self.name = name
    }
}

/// The banners of hidden sessions that run again (chart 14). Keep hidden stops the banner of that session for good.
public enum HiddenBanner {
    public static func rows(_ world: World) -> [HiddenBannerRow] {
        world.hiddenAwake.map { HiddenBannerRow(id: $0, name: world.nodes[$0]?.name ?? $0.raw) }
    }

    public static func keepHidden(_ row: HiddenBannerRow) -> Intent { .hide(.node(row.id), true) }

    public static func unhide(_ row: HiddenBannerRow) -> Intent { .hide(.node(row.id), false) }

    public static func line(_ row: HiddenBannerRow) -> String { "\(row.name) is hidden and runs again." }
}

/// One banner per hidden session that runs again, under the banners of the empty states.
public struct HiddenBanners: View {
    let rows: [HiddenBannerRow]
    let above: Int
    let send: @MainActor (Intent) -> Void

    /// `above` counts the banners that already show, so these start under them.
    public init(rows: [HiddenBannerRow], above: Int = 0, send: @escaping @MainActor (Intent) -> Void) {
        self.rows = rows
        self.above = above
        self.send = send
    }

    public var body: some View {
        VStack(spacing: ToolbarMetrics.spacing) {
            ForEach(rows) { row in
                HStack(spacing: ToolbarMetrics.iconGap) {
                    Image(systemName: "eye.slash")
                    Text(HiddenBanner.line(row))
                    BannerButton(title: "Keep hidden", primary: true) { send(HiddenBanner.keepHidden(row)) }
                    BannerButton(title: "Unhide", primary: false) { send(HiddenBanner.unhide(row)) }
                }
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.primary.ink)
                .padding(.horizontal, ToolbarMetrics.paddingX)
                .frame(height: ToolbarMetrics.height)
                .haloGlass(Capsule())
                .accessibilityElement(children: .contain)
            }
            Spacer()
        }
        .padding(.top, above > 0 ? GraphChrome(banners: above).top + ToolbarMetrics.spacing : ToolbarMetrics.bannerTop)
    }
}
