import Foundation
import HaloKit

/// What a permission request looks like now, one case per state of chart 2.
/// Only a pending request shows a card, a notice and a menu bar row.
public enum AskLook: Sendable, Hashable, CaseIterable {
    case pending, answered, passed, answeredElsewhere, expired, dropped
}

/// The published looks of nodes and permission requests. The composition root passes the one the charts publish,
/// so no surface reads a StatePath.
public protocol AskLookSource: LookSource {
    func look(of permission: Permission) -> AskLook
}
