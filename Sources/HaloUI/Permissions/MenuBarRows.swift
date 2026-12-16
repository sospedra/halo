import HaloKit
import SwiftUI

/// The pending permission rows of the menu bar popover: one row per request across all sessions, oldest first,
/// with Allow, Always allow and Deny. A risky row offers no Always allow.
public struct MenuBarRequests: View {
    let board: AskBoard
    let actions: AskActions

    public init(board: AskBoard, actions: AskActions) {
        self.board = board
        self.actions = actions
    }

    public var body: some View {
        CardClock { now in
            VStack(alignment: .leading, spacing: Metrics.Card.rowSpacing) {
                ForEach(board.requests) { row in MenuBarRequestRow(row: row, now: now, actions: actions) }
            }
        }
    }
}

/// One request in the menu bar: state symbol, name, one line and wait time, then the three answers.
public struct MenuBarRequestRow: View {
    let row: AskRow
    let now: Date
    let actions: AskActions

    public init(row: AskRow, now: Date, actions: AskActions) {
        self.row = row
        self.now = now
        self.actions = actions
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Card.tagPadding.horizontal) {
            HStack(spacing: Metrics.Card.tagPadding.horizontal) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Tokens.Card.needsYou.color)
                Text(row.name).font(TextStyle.ui(TypeScale.body, .semibold).font).foregroundStyle(Tokens.Text.primary.color)
                Spacer(minLength: Metrics.Card.spacing)
                Text(Captions.duration(now.timeIntervalSince(row.since)))
                    .font(TextStyle.mono(TypeScale.caption, .regular).font).foregroundStyle(Tokens.Card.needsYou.color)
                    .accessibilityValue(AskText.exact(row.since))
            }
            Label(row.call.summary, systemImage: AskText.symbol(row.call.verb))
                .font(TextStyle.mono(TypeScale.caption, .regular).font).foregroundStyle(Tokens.Text.secondary.color)
                .lineLimit(1).truncationMode(.middle)
            if let rule = row.rule { RiskyTag(rule: rule) }
            answers
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.name), \(AskText.needsYou)")
    }

    private var answers: some View {
        HStack(spacing: Metrics.Card.buttonSpacing) {
            CardButton(title: PermissionKeys.deny.title) { actions.decide(row.id, PermissionClicks.deny) }
            if !row.isRisky {
                CardButton(title: PermissionKeys.allowAlways.title) { actions.decide(row.id, PermissionClicks.allowAlways) }
            }
            CardButton(title: PermissionKeys.allow.title, primary: true) { actions.decide(row.id, PermissionClicks.allow) }
        }
    }
}
