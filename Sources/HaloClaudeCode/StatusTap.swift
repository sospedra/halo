import Foundation
import HaloKit

// MARK: - The status line payload (C8)

/// C8: Claude Code pipes one JSON object to the status line command after each assistant message.
/// `halo statusline` posts it to /t/<token>. Each field can be absent, and an absent field sends no event.
public enum StatusTap {
    /// The id prefix of every tap event. The fallbacks read it to learn what the tap covers.
    static let prefix = "tap:"

    /// The windows of `rate_limits`, with the name chart 7 knows and the length of the window.
    static let windows: [(key: String, name: String, length: TimeInterval?)] = [
        ("five_hour", "session", 5 * 3_600),
        ("seven_day", "week", 7 * 86_400),
        ("spend_limit", "spend", nil),
    ]

    /// measured(.context), measured(.cost) and measured(.lines) on the session, then one usageWindow per window present.
    public static func events(_ payload: Data, at: Date) -> [Event] {
        guard let body = JSONValue.parse(payload), let session = body.text("session_id") else { return [] }
        let base = prefix + EventKey.hashed([session, Mapping.moment(at), String(decoding: payload, as: UTF8.self)])
        var draft = Draft(base: base, home: Nodes.session(session), at: at)
        for reading in readings(body) { draft.add(.measured(reading), on: draft.home) }
        for window in usage(body, at: at) { draft.add(.usageWindow(window), on: Nodes.core, key: base + "/" + window.name) }
        return draft.events
    }

    static func readings(_ body: JSONValue) -> [Reading] {
        let used = body["context_window"]?["used_percentage"]?.number
        let cost = body["cost"]?["total_cost_usd"]?.number
        let context = used.map { Reading.context(min(1, max(0, $0 / 100))) }
        return [context, cost.map { .cost(dollars($0)) }, lines(body["cost"]).map { .lines($0) }].compactMap { $0 }
    }

    static func lines(_ cost: JSONValue?) -> LineChange? {
        let added = cost?["total_lines_added"]?.number
        let removed = cost?["total_lines_removed"]?.number
        guard added != nil || removed != nil else { return nil }
        return LineChange(added: Int(added ?? 0), removed: Int(removed ?? 0))
    }

    static func usage(_ body: JSONValue, at: Date) -> [UsageWindow] {
        windows.compactMap { window in
            guard let limit = body["rate_limits"]?[window.key], let used = limit["used_percentage"]?.number else { return nil }
            return UsageWindow(name: window.name, used: max(0, used / 100), resetsAt: moment(limit["resets_at"]),
                               length: window.length, readAt: at)
        }
    }

    /// A reset time in seconds or milliseconds since 1970, or as ISO 8601 text.
    static func moment(_ value: JSONValue?) -> Date? {
        if let text = value?.string { return try? Date.ISO8601FormatStyle().parse(text) }
        guard let number = value?.number else { return nil }
        return Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1000 : number)
    }

    /// Dollars to the micro-dollar, so a binary fraction reads as the plain number.
    static func dollars(_ value: Double) -> Decimal {
        var exact = Decimal(value)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 6, .plain)
        return rounded
    }
}

// MARK: - The fallbacks (C8)

/// The C8 fallbacks. Every event of the provider passes through them. For a node the tap has not reached,
/// they add estimates: context from the last transcript usage over the model's window, cost from the
/// tokens at the model's prices, and lines from the Edit and Write calls that succeeded.
/// A session's cost holds its subagents' messages, as the tap's total does.
public struct ReadingFallbacks: Sendable {
    enum Part: String, Sendable { case context, cost, lines }

    struct Tally: Sendable {
        var model: String?
        var last: TokenCount?              // the node's newest message usage
        var spent: Decimal = 0             // its messages at their model's prices, its subagents' included
        var waiting: [TokenCount] = []     // messages read before the node's model was known
        var lines = LineChange(added: 0, removed: 0)
        var covered: Set<Part> = []        // the parts the tap reports for this node
    }

    struct Write: Sendable {
        let session: NodeID
        let lines: LineChange
    }

    var tallies: [NodeID: Tally] = [:]
    var owners: [NodeID: NodeID] = [:]     // a subagent's session
    var writes: [ToolCallID: Write] = [:]  // write calls in flight

    public init() {}

    /// The events, each followed by the estimates it makes.
    public mutating func pass(_ events: [Event]) -> [Event] {
        events.flatMap { [$0] + estimates(after: $0) }
    }

    mutating func estimates(after event: Event) -> [Event] {
        if event.id.raw.hasPrefix(StatusTap.prefix) { return cover(event) }
        switch event.kind {
        case .appeared(let seed): owners[event.subject] = seed.owner
        case .measured(.model(let model)): return modelRead(model, event)
        case .measured(.tokens(let tokens)): return tokensRead(tokens, event)
        case .toolStarted(let call): remember(call, event)
        case .toolEnded(let id, .ok): return wrote(id, event)
        case .toolEnded(let id, .failed): writes[id] = nil
        default: break
        }
        return []
    }

    func session(of node: NodeID) -> NodeID { owners[node] ?? node }

    /// The tap reports these parts for the node from now on, so their estimates stop.
    mutating func cover(_ event: Event) -> [Event] {
        guard case .measured(let reading) = event.kind else { return [] }
        let part: Part? = switch reading {
        case .context: .context
        case .cost: .cost
        case .lines: .lines
        default: nil
        }
        if let part { tallies[event.subject, default: Tally()].covered.insert(part) }
        return []
    }

    // MARK: Context and cost

    mutating func tokensRead(_ tokens: TokenCount, _ event: Event) -> [Event] {
        tallies[event.subject, default: Tally()].last = tokens
        let priced = price(tokens, of: event.subject)
        return contextEstimate(event) + (priced ? costEstimate(event) : [])
    }

    /// Claude Code names the model after the usage of the same message, so waiting messages get priced here.
    mutating func modelRead(_ model: String, _ event: Event) -> [Event] {
        tallies[event.subject, default: Tally()].model = model
        let waiting = tallies[event.subject]?.waiting ?? []
        tallies[event.subject]?.waiting = []
        let priced = waiting.map { price($0, of: event.subject) }.contains(true)
        return contextEstimate(event) + (priced ? costEstimate(event) : [])
    }

    /// Adds one message to its session's cost. False when the model is unknown, or not in the table.
    mutating func price(_ tokens: TokenCount, of node: NodeID) -> Bool {
        guard let model = tallies[node]?.model else {
            tallies[node, default: Tally()].waiting.append(tokens)
            return false
        }
        guard let cost = Models.cost(of: tokens, model: model) else { return false }
        tallies[session(of: node), default: Tally()].spent += cost
        return true
    }

    func contextEstimate(_ event: Event) -> [Event] {
        let tally = tallies[event.subject] ?? Tally()
        guard !tally.covered.contains(.context), let last = tally.last, let model = tally.model,
              let context = Models.context(of: last, model: model) else { return [] }
        return [estimate(.context(context), on: event.subject, after: event)]
    }

    func costEstimate(_ event: Event) -> [Event] {
        let node = session(of: event.subject)
        let tally = tallies[node] ?? Tally()
        guard !tally.covered.contains(.cost), tally.spent > 0 else { return [] }
        return [estimate(.cost(tally.spent), on: node, after: event)]
    }

    // MARK: Lines

    mutating func remember(_ call: ToolCall, _ event: Event) {
        guard call.verb == .write, let lines = call.lines else { return }
        writes[call.id] = Write(session: session(of: event.subject), lines: lines)
    }

    mutating func wrote(_ id: ToolCallID, _ event: Event) -> [Event] {
        guard let write = writes.removeValue(forKey: id) else { return [] }
        var tally = tallies[write.session] ?? Tally()
        tally.lines = LineChange(added: tally.lines.added + write.lines.added, removed: tally.lines.removed + write.lines.removed)
        tallies[write.session] = tally
        guard !tally.covered.contains(.lines) else { return [] }
        return [estimate(.lines(tally.lines), on: write.session, after: event)]
    }

    /// An estimate shares the time and the provider of the event that made it. Its id derives from that event's id,
    /// so a replay of the same input makes the same estimate.
    func estimate(_ reading: Reading, on node: NodeID, after event: Event) -> Event {
        let suffix = node == event.subject ? "" : "@" + node.raw
        let id = EventID(event.id.raw + "/estimate." + EventKey.readingName(reading) + suffix)
        return Event(id: id, at: event.at, provider: event.provider, subject: node, kind: .measured(reading))
    }
}

// MARK: - The status line setup step

/// Halo's config file (§ Storage and restart › Config). It holds the port, the token, the saved status line
/// command and the saved notification keys, with mode 0600. Each writer changes its own keys and keeps the rest.
public enum HaloConfig {
    /// The keys of the status line tap. `halo statusline` reads the same three.
    public static let portKey = "port"
    public static let tokenKey = "token"
    public static let statusLineKey = "statusLine"

    public static func file(home: URL) -> URL {
        home.appending(path: "Library/Application Support/Halo/config.json")
    }

    static func read(_ url: URL) -> [String: JSONValue] {
        SettingsFile.read(url).object ?? [:]
    }

    static func write(_ fields: [String: JSONValue], to url: URL) throws {
        try SettingsFile.write(.object(fields), to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// Setup step 2 (§ Setup steps): save the person's `statusLine` in Halo's config, with the port and the token,
/// then point `statusLine` at `halo statusline`. The reverted step puts the saved command back.
public struct StatusLineSetup: Sendable {
    public static let stepID = "statusLine"
    public static let defaultCommand = "halo statusline"

    public var settingsFile: URL           // ~/.claude/settings.json
    public var configFile: URL             // Halo's config.json
    public var port: UInt16 = 0            // the hook server port, which also serves /t/<token>
    public var token = ""
    public var command = StatusLineSetup.defaultCommand

    public init(settingsFile: URL, configFile: URL) {
        self.settingsFile = settingsFile
        self.configFile = configFile
    }

    /// The step while it is not in place, else nil.
    public func step() -> SetupStep? {
        installed ? nil : SetupStep(id: Self.stepID, title: "Claude Code status line", change: change)
    }

    /// True when statusLine runs Halo's command and the config names this port and token.
    public var installed: Bool {
        let config = HaloConfig.read(configFile)
        return isHalo(SettingsFile.read(settingsFile)["statusLine"])
            && config[HaloConfig.portKey]?.number == Double(port) && config[HaloConfig.tokenKey]?.string == token
    }

    public func apply(_ step: SetupStep) throws {
        guard step.id == Self.stepID else { throw SetupError.unknownStep(step.id) }
        try step.undoes ? revert() : install()
    }

    var change: String {
        let entry = JSONValue.object(["statusLine": .object(["type": .string("command"), "command": .string(command)])])
        return "Save the current statusLine command in Halo's config, then set in ~/.claude/settings.json:\n"
            + SettingsFile.text(entry) + "\n`\(command)` runs the saved command and prints its output unchanged."
    }

    func isHalo(_ entry: JSONValue?) -> Bool {
        let text = entry?["command"]?.string ?? ""
        return text == command || text == Self.defaultCommand || text.hasSuffix("/halo statusline")
    }

    /// The config is written first, so the person's command is saved before settings.json changes.
    func install() throws {
        let settings = SettingsFile.read(settingsFile)
        let current = settings["statusLine"]
        var config = HaloConfig.read(configFile)
        if !isHalo(current) { config[HaloConfig.statusLineKey] = current ?? .null }
        config[HaloConfig.portKey] = .number(Double(port))
        config[HaloConfig.tokenKey] = .string(token)
        try HaloConfig.write(config, to: configFile)
        var fields = settings.object ?? [:]
        var entry = current?.object ?? [:]
        entry["type"] = .string("command")
        entry["command"] = .string(command)
        fields["statusLine"] = .object(entry)
        try SettingsFile.write(.object(fields), to: settingsFile)
    }

    /// Puts the saved statusLine back, or removes the key when there was none.
    /// A statusLine someone changed since stays as it is.
    func revert() throws {
        let settings = SettingsFile.read(settingsFile)
        var config = HaloConfig.read(configFile)
        let saved = config.removeValue(forKey: HaloConfig.statusLineKey)
        if isHalo(settings["statusLine"]) {
            var fields = settings.object ?? [:]
            fields["statusLine"] = saved?.object.map { JSONValue.object($0) }
            try SettingsFile.write(.object(fields), to: settingsFile)
        }
        try HaloConfig.write(config, to: configFile)
    }
}
