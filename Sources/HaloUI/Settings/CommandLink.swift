import Foundation
import SwiftUI

/// The offer of § Install › The halo command: link the halo command inside Halo.app into ~/.local/bin.
/// Settings › Advanced and step 7 of the onboarding share one offer. HaloUI touches no file, so the app
/// reads the link once and runs `halo link`, which writes only in that folder.
@MainActor @Observable public final class CommandLinkOffer {
    public enum Status: Sendable, Equatable {
        case unavailable(String)        // this run has no halo command to link, such as a replay
        case unlinked
        case linking
        case linked(String)             // what `halo link` printed, or that the link is in place
        case failed(String)             // what `halo link` printed, such as another file in the way
    }

    public static let folder = "~/.local/bin"

    public private(set) var status: Status
    @ObservationIgnored private let link: @MainActor () async -> Status

    public init(status: Status, link: @escaping @MainActor () async -> Status) {
        self.status = status
        self.link = link
    }

    /// An offer that links nothing, for previews, tests and replays.
    public static func unavailable(_ reason: String) -> CommandLinkOffer {
        CommandLinkOffer(status: .unavailable(reason)) { .unavailable(reason) }
    }

    /// The person asked for the link. A second press while it runs does nothing.
    public func press() {
        guard canLink else { return }
        status = .linking
        Task { status = await link() }
    }

    /// Link, and Try again after a failure.
    public var canLink: Bool {
        switch status {
        case .unlinked, .failed: true
        default: false
        }
    }

    /// The row keeps its button, dimmed, while `halo link` runs.
    public var showsButton: Bool {
        if case .linking = status { return true }
        return canLink
    }

    public var buttonTitle: String {
        if case .failed = status { return "Try again" }
        return "Link halo"
    }

    /// The line under the offer's title.
    public var line: String {
        switch status {
        case .unavailable(let reason): reason
        case .unlinked: "Run halo in any terminal. Halo links its command into \(Self.folder)."
        case .linking: "Linking halo into \(Self.folder)…"
        case .linked(let line), .failed(let line): line
        }
    }
}

/// Settings › Advanced › Command line: the offer with its button.
struct CommandLinkRow: View {
    let offer: CommandLinkOffer

    var body: some View {
        LabeledContent {
            if offer.showsButton {
                Button(offer.buttonTitle) { offer.press() }.disabled(!offer.canLink)
            }
        } label: {
            VStack(alignment: .leading) {
                Text("halo command")
                Text(offer.line).haloFont(.ui(TypeScale.caption, .regular)).foregroundStyle(Tokens.Text.secondary.color)
            }
        }
    }
}
