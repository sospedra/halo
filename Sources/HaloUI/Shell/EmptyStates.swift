import HaloKit
import SwiftUI

/// The empty states of § Screens › Graph: Claude Code absent, hooks off, and a sky with no session.
/// A setup change someone removed by hand shows a banner that offers to restore it (chart 13). That banner takes
/// the place of the read-only one, because Restore brings the change back.
public struct EmptyStates: View {
    public static let installPage = URL(string: "https://docs.claude.com/en/docs/claude-code/setup")

    let facts: WorldFacts
    let removed: [SetupRow]
    let openSetup: @MainActor () -> Void
    let choose: @MainActor (SetupRow, Bool) -> Void

    /// `choose` turns a removed step's switch on, with Restore, or off, with Not now.
    public init(
        facts: WorldFacts, removed: [SetupRow] = [], openSetup: @escaping @MainActor () -> Void,
        choose: @escaping @MainActor (SetupRow, Bool) -> Void = { _, _ in }
    ) {
        self.facts = facts
        self.removed = removed
        self.openSetup = openSetup
        self.choose = choose
    }

    public var body: some View {
        ZStack {
            if !removed.isEmpty {
                RestoreBanners(rows: removed, choose: choose)
            } else if facts.link == .hookless {
                ReadOnlyBanner(openSetup: openSetup)
            }
            if facts.link == .absent {
                EmptyCard(symbol: "terminal", line: "Claude Code is not installed.", link: Self.installPage)
            } else if facts.isLive, !facts.hasRecentSession {
                EmptyCard(symbol: "waveform.circle", line: "Start a session in any terminal.", link: nil)
            }
        }
    }
}

/// Hooks are off: sessions show from their files, and chat and permissions are hidden (chart 9).
struct ReadOnlyBanner: View {
    let openSetup: @MainActor () -> Void

    var body: some View {
        VStack {
            HStack(spacing: ToolbarMetrics.iconGap) {
                Image(systemName: "eye")
                Text("Halo is read-only. Turn on hooks to answer permissions and chat.")
                BannerButton(title: "Set up", primary: true, action: openSetup)
            }
            .haloFont(.ui(TypeScale.body, .regular))
            .foregroundStyle(Tokens.Text.primary.ink)
            .padding(.horizontal, ToolbarMetrics.paddingX)
            .frame(height: ToolbarMetrics.height)
            .haloGlass(Capsule())
            .padding(.top, ToolbarMetrics.bannerTop)
            Spacer()
        }
    }
}

/// One banner per setup change someone removed by hand, under the top row of capsules.
struct RestoreBanners: View {
    let rows: [SetupRow]
    let choose: @MainActor (SetupRow, Bool) -> Void

    var body: some View {
        VStack(spacing: ToolbarMetrics.spacing) {
            ForEach(rows) { row in
                HStack(spacing: ToolbarMetrics.iconGap) {
                    Image(systemName: "arrow.uturn.backward.circle")
                    Text("Someone removed the \(row.title.lowercased()) change from Claude Code.")
                    BannerButton(title: "Restore", primary: true) { choose(row, true) }
                    BannerButton(title: "Not now", primary: false) { choose(row, false) }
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
        .padding(.top, ToolbarMetrics.bannerTop)
    }
}

/// A text button of a banner, with the full hit area of the banner's height.
struct BannerButton: View {
    let title: String
    let primary: Bool
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .haloFont(.ui(TypeScale.body, primary ? .semibold : .regular))
                .foregroundStyle((primary ? Tokens.accent : Tokens.Text.secondary).ink)
                .padding(.horizontal, ToolbarMetrics.iconGap / 2)
                .frame(minWidth: Metrics.hitArea, minHeight: Metrics.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The Halo mark, or a symbol, with one line in the middle of the sky.
struct EmptyCard: View {
    let symbol: String
    let line: String
    let link: URL?

    var body: some View {
        VStack(spacing: ToolbarMetrics.emptyGap) {
            Image(systemName: symbol)
                .font(.system(size: ToolbarMetrics.emptyMark, weight: .thin))
                .foregroundStyle(Tokens.Text.secondary.ink)
            Text(line)
                .haloFont(.ui(TypeScale.title, .medium))
                .foregroundStyle(Tokens.Text.primary.ink)
            if let link {
                Link("How to install it", destination: link)
                    .haloFont(.ui(TypeScale.body, .regular))
            }
        }
        .frame(maxWidth: ToolbarMetrics.emptyWidth)
        .multilineTextAlignment(.center)
    }
}
