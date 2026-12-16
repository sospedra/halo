import HaloKit
import SwiftUI

/// The empty states of § Screens › Graph: Claude Code absent, hooks off, and a sky with no session.
public struct EmptyStates: View {
    public static let installPage = URL(string: "https://docs.claude.com/en/docs/claude-code/setup")

    let facts: WorldFacts
    let openSetup: @MainActor () -> Void

    public init(facts: WorldFacts, openSetup: @escaping @MainActor () -> Void) {
        self.facts = facts
        self.openSetup = openSetup
    }

    public var body: some View {
        ZStack {
            if facts.link == .hookless { ReadOnlyBanner(openSetup: openSetup) }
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
                Button("Set up", action: openSetup)
                    .buttonStyle(.plain)
                    .font(TextStyle.ui(TypeScale.body, .semibold).font)
                    .foregroundStyle(Tokens.accent.color)
            }
            .font(TextStyle.ui(TypeScale.body, .regular).font)
            .foregroundStyle(Tokens.Text.primary.color)
            .padding(.horizontal, ToolbarMetrics.paddingX)
            .frame(height: ToolbarMetrics.height)
            .haloGlass(Capsule())
            .padding(.top, ToolbarMetrics.bannerTop)
            Spacer()
        }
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
                .foregroundStyle(Tokens.Text.secondary.color)
            Text(line)
                .font(TextStyle.ui(TypeScale.title, .medium).font)
                .foregroundStyle(Tokens.Text.primary.color)
            if let link {
                Link("How to install it", destination: link)
                    .font(TextStyle.ui(TypeScale.body, .regular).font)
            }
        }
        .frame(maxWidth: ToolbarMetrics.emptyWidth)
        .multilineTextAlignment(.center)
    }
}
