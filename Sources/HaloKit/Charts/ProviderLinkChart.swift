import Foundation

extension Charts {
    /// Chart 9. One instance per provider. The instance is the provider ID.
    /// From any state, `providerChanged` moves to the state it names. Chart 2 drops the pending requests.
    public static let providerLink = Chart<Scope, Event>(id: "providerLink", initial: "absent", states: [
        "absent": Row(on: Link.rows),
        "hookless": Row(on: Link.rows),
        "hooked": Row(on: Link.rows),
    ])
}

/// The rows of chart 9.
enum Link {
    static let hooked: StatePath = "hooked"

    static let rows: [Trigger: [Go]] = [
        "providerChanged": ["absent", "hookless", hooked].map { state in
            Go(to: state, when: { _, event in event.kind == .providerChanged(state) })
        },
    ]
}
