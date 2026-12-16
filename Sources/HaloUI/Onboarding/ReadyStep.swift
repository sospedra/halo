import HaloKit
import SwiftUI

/// Step 7: what Halo found while the person read. Sessions that started before the hooks stay read-only
/// until they restart, and Show them points the graph at them.
struct ReadyStep: View {
    let guide: OnboardingGuide

    var body: some View {
        let sky = guide.sky
        VStack(spacing: Metrics.Onboarding.blockGap) {
            StepHeader(title: "Your sky is ready", line: Text(Ready.line(guide.model.world.settings)), centered: true)
                .padding(.top, Metrics.Onboarding.blockGap)
            HStack(spacing: Metrics.Onboarding.shapeGap) {
                CountTile(count: sky.live, label: "live sessions")
                CountTile(count: sky.sessions, label: "sessions in the last 30 days")
                CountTile(count: sky.processes, label: "processes and dev servers")
                CountTile(count: sky.readOnly.count, label: "read-only until they restart", warns: !sky.readOnly.isEmpty)
            }
            if !sky.readOnly.isEmpty { ReadOnlyCallout(count: sky.readOnly.count) { guide.showReadOnly() } }
            if let offer = guide.commandLink { CommandLinkCallout(offer: offer) }
            Text("Open this guide again from Help › Welcome to Halo.")
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.secondary.ink)
        }
        .padding(.bottom, Metrics.Onboarding.padding)
    }
}

/// The line under the title of step 7. It names only what the person kept on.
enum Ready {
    static func line(_ settings: [String: SettingValue]) -> String {
        let menuBar = ShellSettings.flag(ShellSettings.menuBarIcon, in: settings)
        let login = ShellSettings.flag(ShellSettings.openAtLogin, in: settings)
        let first = "Halo found your sessions while you read."
        switch (menuBar, login) {
        case (true, true): return first + " It stays in the menu bar and starts with your Mac."
        case (true, false): return first + " It stays in the menu bar."
        case (false, true): return first + " It starts with your Mac."
        case (false, false): return first
        }
    }

    /// "Two sessions started", "One session started", "12 sessions started".
    static func sessions(_ count: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        let word = count <= 10 ? formatter.string(from: NSNumber(value: count)).map(\.localizedCapitalized) : nil
        return "\(word ?? String(count)) \(count == 1 ? "session" : "sessions")"
    }
}

/// One count of step 7.
struct CountTile: View {
    let count: Int
    let label: String
    var warns = false

    var body: some View {
        VStack(spacing: Metrics.Onboarding.lineGap) {
            Text("\(count)")
                .font(TextStyle.ui(TypeScale.headline, .bold).font.monospacedDigit())
                .foregroundStyle((warns ? Tokens.Onboarding.readOnly : Tokens.Text.primary).ink)
            Text(label)
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.secondary.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Metrics.Onboarding.rowPadding)
        .frame(maxWidth: .infinity, minHeight: Metrics.Onboarding.countHeight)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(Tokens.Onboarding.group.color))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(Tokens.hairline.color, lineWidth: Metrics.hairlineWidth))
        .accessibilityElement(children: .combine)
    }
}

/// The offer to link the halo command into ~/.local/bin, with its button until the link is in place.
struct CommandLinkCallout: View {
    let offer: CommandLinkOffer

    var body: some View {
        HStack(spacing: Metrics.Onboarding.rowGap) {
            VStack(alignment: .leading, spacing: Metrics.Onboarding.lineGap) {
                Text("Use halo in Terminal")
                    .haloFont(.ui(TypeScale.body, .semibold))
                    .foregroundStyle(Tokens.Text.primary.ink)
                Text(offer.line)
                    .haloFont(.ui(TypeScale.body, .regular))
                    .foregroundStyle(Tokens.Text.secondary.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Metrics.Onboarding.rowGap)
            if offer.canLink { SheetButton(title: offer.buttonTitle) { offer.press() } }
        }
        .padding(Metrics.Onboarding.rowPadding)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(Tokens.Onboarding.group.color))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(Tokens.hairline.color, lineWidth: Metrics.hairlineWidth))
    }
}

/// The sessions that started before Halo connected, with Show them.
struct ReadOnlyCallout: View {
    let count: Int
    let show: @MainActor () -> Void

    var body: some View {
        HStack(spacing: Metrics.Onboarding.rowGap) {
            Text("\(Ready.sessions(count)) started before Halo connected. They show in the sky, but chat and permissions begin after they restart.")
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.primary.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Metrics.Onboarding.rowGap)
            SheetButton(title: "Show them", action: show)
        }
        .padding(Metrics.Onboarding.rowPadding)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(Tokens.Onboarding.callout.color))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(Tokens.Onboarding.calloutEdge.color, lineWidth: Metrics.Card.outline))
    }
}
