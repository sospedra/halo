import Charts
import HaloKit
import QuickLookUI
import SwiftUI

/// The content of the chosen tab.
struct TabContent: View {
    let page: InspectorPage
    let tab: InspectorTab
    let controller: InspectorController

    private var world: World { controller.world }
    private var events: [Event] { controller.events[page.node] ?? [] }
    private var node: Node? { world.nodes[page.node] }

    var body: some View {
        switch tab {
        case .chat: chat
        case .transcript: transcript
        case .activity: ScrollView { ActivityList(turns: ActivityLog.turns(scoped(events))) }
        case .files: ScrollView { FilesList(node: page.node, controller: controller, files: ActivityLog.files(events)) }
        case .processes: ScrollView { ProcessesList(node: page.node, controller: controller) }
        case .usage: ScrollView { UsageView(facts: node?.facts ?? Facts()) }
        case .overview: ScrollView { OverviewView(summary: page.summary) }
        case .tools: ScrollView { ToolsList(tools: ActivityLog.tools(events, server: page.name)) }
        case .calls: ScrollView { CallsList(calls: ActivityLog.calls(events, server: page.name), world: world) }
        case .preview: QuickLookPreview(path: node?.facts.path)
        case .changes: ScrollView { CallsList(calls: ActivityLog.calls(events, path: node?.facts.path ?? "").filter { $0.call.verb == .write }, world: world) }
        }
    }

    /// An artifact's Activity tab lists the calls that touched its file.
    private func scoped(_ events: [Event]) -> [Event] {
        guard page.kind == .artifact, let path = node?.facts.path else { return events }
        return events.filter { event in
            guard case .toolStarted(let call) = event.kind else { return true }
            return call.paths.contains(path)
        }
    }

    /// The rows of the node with the Show steps switch above them. A row from another session shows its name.
    private var transcript: some View {
        let rows = controller.rows(of: page.node)
        return VStack(spacing: 0) {
            ChatHeader(controller: controller)
            TranscriptList(rows: rows, names: names(of: rows)) { controller.loadOlder(page.node) }
        }
    }

    private var chat: some View {
        VStack(spacing: 0) {
            transcript
            if !controller.readOnly {
                SendBubbles(node: page.node, controller: controller)
                ComposerView(node: page.node, controller: controller)
            }
        }
    }

    private func names(of rows: [TranscriptItem]) -> [NodeID: String] {
        let senders = rows.compactMap(\.from).compactMap { id in world.nodes[id].map { (id, $0.name) } }
        return Dictionary(senders) { first, _ in first }
    }
}

/// The header of the Chat and Transcript tabs: the switch that shows what the agent did between its messages.
struct ChatHeader: View {
    let controller: InspectorController

    private var steps: Binding<Bool> {
        Binding(get: { controller.showsSteps }, set: controller.setShowsSteps)
    }

    var body: some View {
        HStack(spacing: InspectorMetrics.gap) {
            Spacer(minLength: InspectorMetrics.gap)
            Toggle("Show steps", isOn: steps)
                .toggleStyle(.switch)
                .controlSize(.small)
                .haloFont(InspectorStyle.caption)
                .foregroundStyle(InspectorStyle.secondary)
                .frame(minHeight: Metrics.hitArea)
                .contentShape(Rectangle())
                .help("Show the thinking and the tool calls between the messages")
                // A switch reads as a text and a nameless checkbox. VoiceOver gets one checkbox with its name.
                .accessibilityRepresentation { Toggle("Show steps", isOn: steps) }
        }
        .padding(.horizontal, InspectorMetrics.padding)
    }
}

/// Tool calls grouped by turn, newest first: verb symbol, summary, duration and result.
struct ActivityList: View {
    let turns: [ActivityTurn]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: InspectorMetrics.gap) {
            if turns.isEmpty { Empty(text: "No tool calls in the last 24 hours.") }
            ForEach(turns) { turn in
                Text(turn.summary.isEmpty ? PageText.clock(turn.started) : turn.summary)
                    .haloFont(InspectorStyle.captionStrong).foregroundStyle(InspectorStyle.secondary).lineLimit(1)
                ForEach(turn.calls) { CallRow(call: $0) }
            }
        }
        .padding(InspectorMetrics.padding)
    }
}

struct CallRow: View {
    let call: ActivityCall

    var body: some View {
        HStack(spacing: InspectorMetrics.gap) {
            Image(systemName: ActivityLog.symbol(call.call.verb))
                .foregroundStyle((call.failed ? Tokens.State.error : Tokens.Text.secondary).ink)
            Text(call.call.summary).haloFont(InspectorStyle.mono).foregroundStyle(InspectorStyle.primary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: InspectorMetrics.gap)
            Text(result).haloFont(InspectorStyle.mono).foregroundStyle((call.failed ? Tokens.State.error : Tokens.Text.tertiary).ink)
        }
        .accessibilityElement(children: .combine)
    }

    private var result: String {
        let duration = call.duration.map { String(format: "%.1fs", $0) } ?? "running"
        let lines = call.call.lines.map { PageText.lines($0) + PageText.separator } ?? ""
        switch call.outcome {
        case .failed(let why): return lines + duration + PageText.separator + why
        case .ok, nil: return lines + duration
        }
    }
}

/// Artifacts first, then every file the session read or wrote. A row opens the file's inspector when it has one.
struct FilesList: View {
    let node: NodeID
    let controller: InspectorController
    let files: [(path: String, verb: ToolVerb)]

    var body: some View {
        let world = controller.world
        let artifacts = world.edges.values.filter { $0.from == node && $0.to != node }
            .compactMap { world.nodes[$0.to] }.filter { $0.kind == .artifact }.sorted { $0.name < $1.name }
        let byPath = Dictionary(artifacts.compactMap { a in a.facts.path.map { ($0, a.id) } }, uniquingKeysWith: { first, _ in first })
        LazyVStack(alignment: .leading, spacing: InspectorMetrics.gap) {
            if artifacts.isEmpty && files.isEmpty { Empty(text: "No files yet.") }
            ForEach(artifacts, id: \.id) { artifact in
                fileRow(artifact.facts.path ?? artifact.name, symbol: InspectorStyle.glyph(.artifact), node: artifact.id)
            }
            ForEach(files.filter { byPath[$0.path] == nil }, id: \.path) { file in
                fileRow(file.path, symbol: ActivityLog.symbol(file.verb), node: nil)
            }
        }
        .padding(InspectorMetrics.padding)
    }

    private func fileRow(_ path: String, symbol: String, node: NodeID?) -> some View {
        Button { node.map { controller.open($0) } } label: {
            Label { Text(PageText.home(path)).haloFont(InspectorStyle.mono).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: symbol) }
                .foregroundStyle(node == nil ? InspectorStyle.secondary : InspectorStyle.primary)
        }
        .buttonStyle(.plain)
        .disabled(node == nil)
    }
}

/// Running first, then exited. A port is a link to http://localhost:<port>.
struct ProcessesList: View {
    let node: NodeID
    let controller: InspectorController

    var body: some View {
        let looks = ChartLooks()
        let processes = controller.world.nodes.values.filter { $0.owner == node && $0.kind == .process }
            .map { ($0, looks.look(of: $0)) }
            .sorted { (Self.order($0.1), $1.0.since) < (Self.order($1.1), $0.0.since) }
        LazyVStack(alignment: .leading, spacing: InspectorMetrics.gap) {
            if processes.isEmpty { Empty(text: "No processes.") }
            ForEach(processes, id: \.0.id) { process, look in
                HStack(spacing: InspectorMetrics.gap) {
                    Image(systemName: InspectorStyle.symbol(look)).foregroundStyle(InspectorStyle.tone(look))
                    Button(process.name) { controller.open(process.id) }.buttonStyle(.plain).haloFont(InspectorStyle.mono)
                    Spacer(minLength: InspectorMetrics.gap)
                    ForEach(process.facts.ports, id: \.self) { port in
                        if let url = URL(string: "http://localhost:\(port)") { Link(":\(port)", destination: url).haloFont(InspectorStyle.mono) }
                    }
                    if let exit = process.facts.exit { Text("exit \(exit)").haloFont(InspectorStyle.mono).foregroundStyle(InspectorStyle.tertiary) }
                }
            }
        }
        .padding(InspectorMetrics.padding)
    }

    static func order(_ look: NodeLook) -> Int {
        look == .running || look == .listening ? 0 : 1
    }
}

/// Tokens by type, cost and context.
struct UsageView: View {
    let facts: Facts

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.padding) {
            if let tokens = facts.tokens {
                Chart(Self.bars(tokens), id: \.0) { bar in
                    BarMark(x: .value("Type", bar.0), y: .value("Tokens", bar.1)).foregroundStyle(InspectorStyle.accent)
                }
                .frame(height: InspectorMetrics.chartHeight)
            } else {
                Empty(text: "No token reading yet.")
            }
            SummaryStrip(items: PageSummary.session(facts).filter { ["Context", "Cost", "Model"].contains($0.label) })
        }
        .padding(.vertical, InspectorMetrics.padding)
    }

    static func bars(_ tokens: TokenCount) -> [(String, Int)] {
        [("Input", tokens.input), ("Output", tokens.output), ("Cache read", tokens.cacheRead), ("Cache write", tokens.cacheWrite)]
    }
}

/// The process facts, with Reveal in Finder in the footer.
struct OverviewView: View {
    let summary: [SummaryItem]

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.gap) {
            ForEach(summary, id: \.label) { item in
                HStack {
                    Text(item.label).haloFont(InspectorStyle.caption).foregroundStyle(InspectorStyle.tertiary)
                    Spacer(minLength: InspectorMetrics.gap)
                    Text(item.value).haloFont(InspectorStyle.mono).foregroundStyle(InspectorStyle.primary).textSelection(.enabled)
                }
            }
        }
        .padding(InspectorMetrics.padding)
    }
}

/// The tools of a connection with their call counts.
struct ToolsList: View {
    let tools: [(tool: String, count: Int)]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: InspectorMetrics.gap) {
            if tools.isEmpty { Empty(text: "No calls in the last 24 hours.") }
            ForEach(tools, id: \.tool) { tool in
                HStack {
                    Text(tool.tool).haloFont(InspectorStyle.mono).foregroundStyle(InspectorStyle.primary)
                    Spacer(minLength: InspectorMetrics.gap)
                    Text("\(tool.count)").haloFont(InspectorStyle.mono).foregroundStyle(InspectorStyle.secondary)
                }
            }
        }
        .padding(InspectorMetrics.padding)
    }
}

/// Recent calls with their caller and result. The Changes tab lists each write the same way, with its author.
struct CallsList: View {
    let calls: [ActivityCall]
    let world: World

    var body: some View {
        LazyVStack(alignment: .leading, spacing: InspectorMetrics.gap) {
            if calls.isEmpty { Empty(text: "Nothing in the last 24 hours.") }
            ForEach(calls) { call in
                VStack(alignment: .leading, spacing: InspectorMetrics.tightGap) {
                    Text((world.nodes[call.call.by ?? call.subject]?.name ?? "") + PageText.separator + PageText.ago(call.started, world.at))
                        .haloFont(InspectorStyle.caption).foregroundStyle(InspectorStyle.tertiary)
                    CallRow(call: call)
                }
            }
        }
        .padding(InspectorMetrics.padding)
    }
}

/// The artifact through Quick Look.
struct QuickLookPreview: NSViewRepresentable {
    let path: String?

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact) ?? QLPreviewView()
        view.shouldCloseWithWindow = false
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        let url = path.map { URL(filePath: $0) as NSURL }
        if (view.previewItem as? NSURL) != url { view.previewItem = url }
    }
}

struct Empty: View {
    let text: String

    var body: some View {
        Text(text).haloFont(InspectorStyle.body).foregroundStyle(InspectorStyle.tertiary)
    }
}
