import HaloKit
import SwiftUI

/// The title of a step and its one line under it.
struct StepHeader: View {
    let title: String
    let line: Text
    var centered = false

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: Metrics.Onboarding.titleGap) {
            Text(title)
                .font(TextStyle.ui(TypeScale.headline, .bold).font)
                .foregroundStyle(Tokens.Text.primary.color)
                .accessibilityAddTraits(.isHeader)
            line
                .font(TextStyle.ui(TypeScale.body, .regular).font)
                .foregroundStyle(Tokens.Text.secondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(centered ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }
}

/// Rows in one rounded group, with a hairline between two rows.
struct GroupList<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content()) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Rectangle().fill(Tokens.Onboarding.separator.color).frame(height: Metrics.hairlineWidth) }
                    row
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(Tokens.Onboarding.group.color))
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(Tokens.hairline.color, lineWidth: Metrics.hairlineWidth)
        )
    }
}

/// One row of a group: a symbol on a tinted tile, a title, a line, and the row's control at the trailing edge.
struct GroupRow<Trailing: View, Extra: View>: View {
    let symbol: String
    let tint: Tone
    let title: String
    let line: String
    @ViewBuilder var extra: () -> Extra
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: Metrics.Onboarding.rowGap) {
            IconTile(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: Metrics.Onboarding.lineGap) {
                Text(title).font(TextStyle.ui(TypeScale.body, .semibold).font).foregroundStyle(Tokens.Text.primary.color)
                Text(line).font(TextStyle.ui(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.secondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                extra()
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Metrics.Onboarding.rowGap)
            trailing()
        }
        .padding(Metrics.Onboarding.rowPadding)
    }
}

extension GroupRow where Extra == EmptyView {
    init(symbol: String, tint: Tone, title: String, line: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.init(symbol: symbol, tint: tint, title: title, line: line, extra: { EmptyView() }, trailing: trailing)
    }
}

/// An SF Symbol in white on a rounded tile of a tone.
struct IconTile: View {
    let symbol: String
    let tint: Tone

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: Metrics.Onboarding.tileSymbol, weight: .semibold))
            .foregroundStyle(Tokens.Text.primary.color)
            .frame(width: Metrics.Onboarding.tile, height: Metrics.Onboarding.tile)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(tint.color))
            .accessibilityHidden(true)
    }
}

/// A capsule button of the sheet: accent for the main action, a faint fill for the other ones.
struct SheetButton: View {
    let title: String
    var primary = false
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(TextStyle.ui(TypeScale.body, .semibold).font)
                .foregroundStyle(Tokens.Text.primary.color)
                .padding(.horizontal, Metrics.Onboarding.buttonPaddingX)
                .frame(minWidth: Metrics.hitArea, minHeight: Metrics.Onboarding.buttonHeight)
                .background(Capsule().fill((primary ? Tokens.accent : Tokens.Onboarding.control).color))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The key caps of one key equivalent, such as ⌘ and J for "⌘J". A named key, such as Space, is one cap.
struct KeyCaps: View {
    let keys: String

    static let modifiers: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]

    static func caps(_ keys: String) -> [String] {
        let marks = keys.prefix { modifiers.contains($0) }.map(String.init)
        let rest = String(keys.dropFirst(marks.count))
        return marks + (rest.isEmpty ? [] : [rest])
    }

    var body: some View {
        HStack(spacing: Metrics.Onboarding.keyGap) {
            ForEach(Array(Self.caps(keys).enumerated()), id: \.offset) { _, cap in
                Text(cap)
                    .font(TextStyle.ui(TypeScale.caption, .medium).font)
                    .foregroundStyle(Tokens.Text.primary.color)
                    .padding(.horizontal, Metrics.Onboarding.keyCapPadding)
                    .frame(minWidth: Metrics.Onboarding.keyCap, minHeight: Metrics.Onboarding.keyCap)
                    .background(RoundedRectangle(cornerRadius: Metrics.Onboarding.keyCapRadius, style: .continuous).fill(Tokens.Onboarding.keyCap.color))
                    .overlay(
                        RoundedRectangle(cornerRadius: Metrics.Onboarding.keyCapRadius, style: .continuous)
                            .strokeBorder(Tokens.hairline.color, lineWidth: Metrics.hairlineWidth)
                    )
            }
        }
        .accessibilityLabel(keys)
    }
}

/// A lesson picture at the screen's scale.
struct SpecimenImage: View {
    let image: CGImage?

    var body: some View {
        if let image {
            Image(decorative: image, scale: Specimens.scale)
        }
    }
}
