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
        let added = cost?["total_lines_added"]?.count
        let removed = cost?["total_lines_removed"]?.count
        guard added != nil || removed != nil else { return nil }
        return LineChange(added: added ?? 0, removed: removed ?? 0)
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
/// they add estimates: context from the last transcript usage over the model's window, the cost of each
/// message at the model's prices, and lines from the Edit and Write calls that succeeded.
/// A subagent's messages count on its session, as the tap's total does. The reducer adds each
/// `estimatedCost` until a real cost arrives (decision 9.19).
public struct ReadingFallbacks: Sendable {
    enum Part: String, Sendable { case context, cost, lines }

    struct Tally: Sendable {
        var model: String?
        var last: TokenCount?              // the node's newest message usage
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
        return contextEstimate(event) + costEstimate(price(tokens, of: event.subject), event)
    }

    /// Claude Code names the model after the usage of the same message, so waiting messages get priced here.
    mutating func modelRead(_ model: String, _ event: Event) -> [Event] {
        tallies[event.subject, default: Tally()].model = model
        let waiting = tallies[event.subject]?.waiting ?? []
        tallies[event.subject]?.waiting = []
        let costs = waiting.compactMap { price($0, of: event.subject) }
        return contextEstimate(event) + costEstimate(costs.isEmpty ? nil : costs.reduce(0, +), event)
    }

    /// One message at its model's prices. Nil while the model is unknown, or when it is not in the table.
    mutating func price(_ tokens: TokenCount, of node: NodeID) -> Decimal? {
        guard let model = tallies[node]?.model else {
            tallies[node, default: Tally()].waiting.append(tokens)
            return nil
        }
        return Models.cost(of: tokens, model: model)
    }

    func contextEstimate(_ event: Event) -> [Event] {
        let tally = tallies[event.subject] ?? Tally()
        guard !tally.covered.contains(.context), let last = tally.last, let model = tally.model,
              let context = Models.context(of: last, model: model) else { return [] }
        return [estimate(.context(context), on: event.subject, after: event)]
    }

    /// The estimated cost of the messages just priced, on their session.
    func costEstimate(_ cost: Decimal?, _ event: Event) -> [Event] {
        let node = session(of: event.subject)
        guard let cost, cost > 0, tallies[node]?.covered.contains(.cost) != true else { return [] }
        return [estimate(.estimatedCost(cost), on: node, after: event)]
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

/// Where the status line step points the tap: the halo command to run and the data folder that holds config.json.
/// The app names both once at launch, before the provider starts. Without them the step writes the bare
/// `halo` command and reads the config in ~/Library/Application Support/Halo.
public struct TapPlace: Sendable, Equatable {
    public var helper: URL?                // the halo command inside Halo.app
    public var dataFolder: URL?            // the app's data folder: Halo, or Halo-dev in a dev run

    public init(helper: URL? = nil, dataFolder: URL? = nil) {
        self.helper = helper
        self.dataFolder = dataFolder
    }

    private static let named = Locked(TapPlace())

    /// This run's place.
    public static var current: TapPlace {
        get { named.read { $0 } }
        set { named.write { $0 = newValue } }
    }
}

/// Halo's config file (§ Storage and restart › Config). It holds the port, the token, the saved status line
/// command and the saved notification keys, with mode 0600. Each writer changes its own keys and keeps the rest.
public enum HaloConfig {
    /// The keys of the status line tap. `halo statusline` reads the same three.
    public static let portKey = "port"
    public static let tokenKey = "token"
    public static let statusLineKey = "statusLine"

    /// config.json in the data folder the app named, else in ~/Library/Application Support/Halo.
    public static func file(home: URL) -> URL {
        let folder = TapPlace.current.dataFolder ?? home.appending(path: "Library/Application Support/Halo")
        return folder.appending(path: "config.json")
    }

    /// The config for readers. A missing or broken file reads as empty.
    static func read(_ url: URL) -> [String: JSONValue] {
        SettingsFile.read(url).object ?? [:]
    }

    /// The config before a change. A broken file throws, so a saved command is never lost.
    static func fields(_ url: URL) throws -> [String: JSONValue] {
        try SettingsFile.fields(url)
    }

    /// Changes the config through the safe writer, with mode 0600.
    static func edit(_ url: URL, _ change: (inout [String: JSONValue]) throws -> Void) throws {
        try SettingsFile.edit(url, mode: 0o600, change)
    }
}

/// Setup step 2 (§ Setup steps): save the person's `statusLine` in Halo's config, with the port and the token,
/// then point `statusLine` at the halo command. The command names the halo command by its absolute path and
/// the data folder with `--data`, so it runs without PATH and reads this run's config. The reverted step
/// puts the saved command back.
public struct StatusLineSetup: Sendable {
    public static let stepID = "statusLine"
    public static let defaultCommand = "halo statusline"

    public var settingsFile: URL           // ~/.claude/settings.json
    public var configFile: URL             // Halo's config.json, in the data folder the command names
    public var port: UInt16 = 0            // the hook server port, which also serves /t/<token>
    public var token = ""
    public var helper = TapPlace.current.helper   // the halo command. nil writes the bare `halo`

    public init(settingsFile: URL, configFile: URL) {
        self.settingsFile = settingsFile
        self.configFile = configFile
    }

    /// The status line command, such as `"/Applications/Halo.app/Contents/Helpers/halo" statusline --data "<folder>"`.
    public var command: String {
        let program = helper.map { TapCommand.quoted($0.path) } ?? "halo"
        return "\(program) statusline --data \(TapCommand.quoted(configFile.deletingLastPathComponent().path))"
    }

    /// The step while it is not in place, else nil.
    public func step() -> SetupStep? {
        installed ? nil : SetupStep(id: Self.stepID, title: "Claude Code status line", change: change)
    }

    /// True when statusLine runs this exact command and the config names this port and token.
    /// An older form of the tap, such as the bare `halo statusline`, lists the step again.
    public var installed: Bool {
        let config = HaloConfig.read(configFile)
        return SettingsFile.read(settingsFile)["statusLine"]?["command"]?.string == command
            && config[HaloConfig.portKey]?.number == Double(port) && config[HaloConfig.tokenKey]?.string == token
    }

    public func apply(_ step: SetupStep) throws {
        guard step.id == Self.stepID else { throw SetupError.unknownStep(step.id) }
        try step.undoes ? revert() : install()
    }

    var change: String {
        let entry = JSONValue.object(["statusLine": .object(["type": .string("command"), "command": .string(command)])])
        return "Save the current statusLine command in Halo's config, then set in ~/.claude/settings.json:\n"
            + SettingsFile.text(entry) + "\nHalo's command runs the saved command and prints its output unchanged."
    }

    /// Any form of the tap: this command, the bare `halo statusline`, or any path to a halo command.
    func isHalo(_ entry: JSONValue?) -> Bool {
        TapCommand.isTap(entry?["command"]?.string ?? "")
    }

    /// The person's own statusLine: any value that is not the tap. Only such a value replaces the saved copy,
    /// so a statusLine removed by hand never erases the saved command.
    func isOwn(_ entry: JSONValue?) -> Bool {
        guard let entry, entry != .null else { return false }
        return !isHalo(entry)
    }

    /// The config is written first, so the person's command is saved before settings.json changes.
    func install() throws {
        try TapPlacement.check(helper)
        try SettingsFile.edit(settingsFile) { fields in
            let current = fields["statusLine"]
            try HaloConfig.edit(configFile) { config in
                if isOwn(current) { config[HaloConfig.statusLineKey] = current }
                config[HaloConfig.portKey] = .number(Double(port))
                config[HaloConfig.tokenKey] = .string(token)
            }
            var entry = current?.object ?? [:]
            entry["type"] = .string("command")
            entry["command"] = .string(command)
            fields["statusLine"] = .object(entry)
        }
    }

    /// Puts the saved statusLine back, or removes the key when there was none.
    /// A statusLine someone changed since stays as it is. The saved copy goes last, so a refused write keeps it.
    func revert() throws {
        let saved = try HaloConfig.fields(configFile)[HaloConfig.statusLineKey]
        try SettingsFile.edit(settingsFile) { fields in
            guard isHalo(fields["statusLine"]) else { return }
            fields["statusLine"] = saved?.object.map { JSONValue.object($0) }
        }
        try HaloConfig.edit(configFile) { $0[HaloConfig.statusLineKey] = nil }
    }
}

/// Where the halo command of the tap lives. A copy of Halo that runs from a disk image, or from the read-only
/// copy macOS makes of an app it translocates, goes away, and every status line would go blank with it.
/// So the tap names only a copy that stays: not translocated, and not on a read-only volume.
enum TapPlacement {
    static func check(_ helper: URL?) throws {
        guard let helper, isTranslocated(helper) || isReadOnly(helper) else { return }
        throw TapRefusal.notInstalled
    }

    static func isTranslocated(_ url: URL) -> Bool {
        url.pathComponents.contains("AppTranslocation")
    }

    /// True when the volume of the path, or of its nearest folder that exists, is mounted read-only.
    static func isReadOnly(_ url: URL) -> Bool {
        var place = url.standardizedFileURL
        var volume = statfs()
        while statfs(place.path, &volume) != 0 {
            guard place.path != "/" else { return false }
            place = place.deletingLastPathComponent()
        }
        return volume.f_flags & UInt32(MNT_RDONLY) != 0
    }
}

/// Why the status line step wrote nothing. The setup step shows the line with Retry.
enum TapRefusal: Error, Equatable, LocalizedError {
    case notInstalled

    var errorDescription: String? {
        "Move Halo to the Applications folder and open it from there, then Retry. This copy runs from a disk image "
            + "or a temporary place, and the status line would stop when it goes."
    }
}

/// The status line command as sh reads it.
enum TapCommand {
    /// A path in double quotes, so spaces stay in one word. The four characters sh still reads there get a backslash.
    static func quoted(_ path: String) -> String {
        let escaped = path.reduce(into: "") { text, character in
            if "\"\\$`".contains(character) { text.append("\\") }
            text.append(character)
        }
        return "\"\(escaped)\""
    }

    /// True when the command runs a program named halo with `statusline` among its arguments.
    static func isTap(_ command: String) -> Bool {
        let words = ShellWords.split(command)
        guard let program = words.first else { return false }
        return URL(filePath: program).lastPathComponent == "halo" && words.dropFirst().contains("statusline")
    }
}

/// Splits a command line into words as sh does for plain words: blanks separate, quotes group, a backslash escapes.
struct ShellWords {
    private var words: [String] = []
    private var word: String?
    private var quote: Character?
    private var escaped = false

    static func split(_ line: String) -> [String] {
        var reader = ShellWords()
        line.forEach { reader.take($0) }
        reader.close()
        return reader.words
    }

    private mutating func take(_ character: Character) {
        if escaped {
            escaped = false
            return append(character)
        }
        switch (quote, character) {
        case (nil, " "), (nil, "\t"): close()
        case (nil, "\""), (nil, "'"): open(character)
        case (.some(let mark), _) where character == mark: quote = nil
        case (.some("'"), _): append(character)
        case (_, "\\"): escaped = true
        default: append(character)
        }
    }

    private mutating func open(_ mark: Character) {
        quote = mark
        word = word ?? ""
    }

    private mutating func append(_ character: Character) {
        word = (word ?? "") + String(character)
    }

    private mutating func close() {
        if let word { words.append(word) }
        word = nil
    }
}
