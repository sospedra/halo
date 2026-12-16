import Foundation
import HaloKit

/// One step of the mapping: the ledger it folds over, and the draft it writes.
struct Fold: Sendable {
    var ledger: Ledger
    var draft: Draft

    mutating func add(_ kind: EventKind, on node: NodeID) {
        draft.add(kind, on: node)
    }

    /// Runs `body` on a fold that owns the ledger alone, so no row copies it.
    static func run(_ ledger: inout Ledger, _ draft: Draft, _ body: (inout Fold) -> Void) -> Draft {
        var fold = Fold(ledger: ledger, draft: draft)
        ledger = Ledger()
        body(&fold)
        ledger = fold.ledger
        return fold.draft
    }
}

/// How a subagent is first seen: its id, the session it runs in, and its task.
struct AgentSighting: Sendable {
    let id: String
    let session: String
    let title: String
}

/// How a node is first seen: where it works and what names it.
struct Sighting: Sendable {
    var project: String?
    var hints: NameHints
}

/// The whole knowledge of Claude Code that reaches the core (§ Mapping to events).
/// Each row is a pure function: one input and the ledger in, zero or more events out. No I/O, no clock.
enum Mapping {
    /// The input a hook row works on.
    struct Context: Sendable {
        let hook: Hook
        let session: String
        var node: NodeID { Nodes.session(session) }
    }

    typealias HookRow = @Sendable (Context, inout Fold) -> Void

    static let hookRows: [String: HookRow] = [
        "SessionStart": sessionStarted,
        "SessionEnd": sessionEnded,
        "UserPromptSubmit": promptSubmitted,
        "PreToolUse": toolStarted,
        "PostToolUse": toolSucceeded,
        "PostToolUseFailure": toolFailed,
        "PermissionRequest": permissionRequested,
        "PermissionDenied": { _, _ in },     // the release step already sent unblocked
        "Stop": turnStopped,
        "StopFailure": turnFailed,
        "Interrupt": { context, fold in endTurn(context, .interrupted, &fold) },
        "SubagentStart": subagentStarted,
        "SubagentStop": subagentStopped,
        "TeammateIdle": teammateIdle,
        "TaskCreated": { context, fold in countTask(context, done: false, &fold) },
        "TaskCompleted": { context, fold in countTask(context, done: true, &fold) },
        "PreCompact": { context, fold in fold.add(.measured(.compacting(true)), on: context.node) },
        "PostCompact": { context, fold in fold.add(.measured(.compacting(false)), on: context.node) },
        "CwdChanged": folderChanged,
    ]

    /// Hooks that name an agent but must not announce it on their own.
    static let agentHooks: Set<String> = ["SubagentStart", "SubagentStop", "TeammateIdle"]

    /// Hooks that report a wait Claude Code already shows. They never end a block.
    static let reportOnlyHooks: Set<String> = ["Notification"]

    static func map(_ hook: Hook, _ ledger: inout Ledger) -> Draft {
        let home = hook.agent.map(Nodes.subagent) ?? hook.session.map(Nodes.session) ?? Nodes.core
        return Fold.run(&ledger, Draft(base: EventKey.base(hook), home: home, at: hook.at)) { fold in
            guard let session = hook.session else {
                return fold.add(.unknown(name: hook.name, payload: hook.raw), on: Nodes.core)
            }
            guard fold.ledger.presence(session) != .ended else { return }
            let context = Context(hook: hook, session: session)
            release(context, &fold)
            guard admitSession(context, &fold), admitAgent(context, &fold) else { return }
            let row = hookRows[hook.name] ?? unknownHook
            row(context, &fold)
            fold.ledger.sessions[session]?.lastSeen = hook.at
        }
    }

    // MARK: - Steps before every row

    /// Decision 9.4: a blocked agent gets unblocked before the next hook of the same session and agent maps.
    static func release(_ context: Context, _ fold: inout Fold) {
        let hook = context.hook
        guard !reportOnlyHooks.contains(hook.name),
              let held = fold.ledger.sessions[context.session]?.holds.removeValue(forKey: hook.agentKey) else { return }
        fold.add(.unblocked, on: fold.ledger.node(session: context.session, agent: hook.agentKey))
        fold.draft.released.append(held)
    }

    /// Announces an unknown session, and again a session that vanished. False drops the hook.
    static func admitSession(_ context: Context, _ fold: inout Fold) -> Bool {
        let hook = context.hook
        let ending = hook.name == "SessionEnd"
        switch fold.ledger.presence(context.session) {
        case nil:
            guard !ending else { return false }
            fold.draft.fresh = true
            announce(context.session, sighting(of: hook), &fold)
        case .gone:
            guard !ending || hook.body.text("reason") == "clear" else { return false }
            if !ending { announce(context.session, sighting(of: hook), &fold) }
        case .live, .ended:
            break
        }
        note(context, &fold)
        return true
    }

    static func sighting(of hook: Hook) -> Sighting {
        let prompt = hook.name == "UserPromptSubmit" && !hook.isTaskNotification ? Line.first(hook.prompt) : nil
        let hints = NameHints(agent: hook.body.text("session_title"), prompt: prompt, folder: Line.folderName(hook.cwd))
        return Sighting(project: hook.cwd, hints: hints)
    }

    /// Keeps what every hook tells about its session: the transcript path and the agent's current name.
    static func note(_ context: Context, _ fold: inout Fold) {
        let hook = context.hook
        if let path = hook.body.text("transcript_path") { noteTranscript(path, of: context.session, &fold) }
        guard let name = hook.body.text("session_title") else { return }
        label(context.session, .agentName(name), &fold)
    }

    /// Contract C-2: measured(.transcript) when a session's transcript path becomes known or changes.
    static func noteTranscript(_ path: String, of session: String, _ fold: inout Fold) {
        guard let record = fold.ledger.sessions[session], record.transcript != path else { return }
        fold.ledger.sessions[session]?.transcript = path
        fold.add(.measured(.transcript(path)), on: Nodes.session(session))
    }

    /// Announces a subagent the first time one of its hooks arrives. False drops a hook of an agent that ended.
    static func admitAgent(_ context: Context, _ fold: inout Fold) -> Bool {
        guard let agent = context.hook.agent, !agentHooks.contains(context.hook.name) else { return true }
        guard let record = fold.ledger.agents[agent] else {
            appearAgent(context, agent, &fold)
            return true
        }
        return !record.ended
    }

    /// Decision 9.15: a subagent appears working, so its tool calls run in live.working.
    static func appearAgent(_ context: Context, _ agent: String, _ fold: inout Fold) {
        let launch = fold.ledger.newestOpenCall(context.session, tool: "Agent")?.shape.input.text("description")
        let title = launch ?? context.hook.body.text("agent_type") ?? "subagent"
        announceAgent(AgentSighting(id: agent, session: context.session, title: title), &fold)
    }

    static func announceAgent(_ sighting: AgentSighting, _ fold: inout Fold) {
        let project = fold.ledger.sessions[sighting.session]?.project ?? ""
        fold.ledger.agents[sighting.id] = AgentRecord(session: sighting.session, kind: .subagent)
        let owner = Nodes.session(sighting.session)
        let seed = NodeSeed(kind: .subagent, project: ProjectID(project), owner: owner, hints: NameHints(title: sighting.title))
        let node = Nodes.subagent(sighting.id)
        fold.add(.appeared(seed), on: node)
        fold.add(.turnStarted(TurnStart(summary: sighting.title)), on: node)
    }

    /// The node that made the hook: the session, or the subagent that runs inside it.
    static func actor(_ context: Context, _ fold: Fold) -> NodeID {
        fold.ledger.node(session: context.session, agent: context.hook.agentKey)
    }

    // MARK: - Session rows

    static func sessionStarted(_ context: Context, _ fold: inout Fold) {
        let hook = context.hook
        if let launch = hook.launch { remember(launch, of: context.session, &fold) }
        switch hook.body.text("source") {
        case "compact": fold.add(.measured(.compacting(false)), on: context.node)
        case "clear": linkClear(context, .started, &fold)
        case "fork": linkCopy(context, note: "fork", &fold)
        case "resume" where fold.draft.fresh: linkCopy(context, note: "resumed", &fold)
        default: break
        }
    }

    static func remember(_ launch: Launch, of session: String, _ fold: inout Fold) {
        if let pid = launch.pid { notePID(pid, of: session, &fold) }
        guard let known = fold.ledger.sessions[session]?.launch else { return }
        fold.ledger.sessions[session]?.launch.socket = launch.socket ?? known.socket
        fold.ledger.sessions[session]?.launch.token = launch.token ?? known.token
    }

    /// measured(.pid) when the session's process becomes known or changes.
    static func notePID(_ pid: Int32, of session: String, _ fold: inout Fold) {
        fold.ledger.pids[pid] = session
        guard let record = fold.ledger.sessions[session], record.launch.pid != pid else { return }
        fold.ledger.sessions[session]?.launch.pid = pid
        fold.add(.measured(.pid(pid)), on: Nodes.session(session))
    }

    /// A name line or field, as its own reading, when it changes. `.name` is the name the person set,
    /// `.agentName` the agent's current name, `.title` the generated title (decision 9.9).
    static func label(_ session: String, _ reading: Reading, _ fold: inout Fold) {
        guard fold.ledger.relabel(session, reading) else { return }
        fold.add(.measured(reading), on: Nodes.session(session))
    }

    static func sessionEnded(_ context: Context, _ fold: inout Fold) {
        guard context.hook.body.text("reason") == "clear" else { return vanish(context.session, &fold) }
        releaseAll(context.session, &fold)
        fold.ledger.sessions[context.session]?.presence = .ended
        fold.add(.ended, on: context.node)
        linkClear(context, .ended, &fold)
    }

    /// Decision 9.4 for a session that goes: every agent it blocked gets unblocked first.
    static func releaseAll(_ session: String, _ fold: inout Fold) {
        for (agent, held) in (fold.ledger.sessions[session]?.holds ?? [:]).sorted(by: { $0.key < $1.key }) {
            fold.add(.unblocked, on: fold.ledger.node(session: session, agent: agent))
            fold.draft.released.append(held)
        }
        fold.ledger.sessions[session]?.holds = [:]
        fold.ledger.sessions[session]?.openCalls = []
    }

    /// Its process is gone. It stays resumable.
    static func vanish(_ session: String, _ fold: inout Fold) {
        releaseAll(session, &fold)
        fold.ledger.sessions[session]?.presence = .gone
        fold.ledger.sessions[session]?.goneAt = fold.draft.at
        fold.add(.vanished, on: Nodes.session(session))
    }

    /// Announces a session that a hook, a file, a socket or the roster found.
    static func announce(_ session: String, _ sighting: Sighting, _ fold: inout Fold) {
        fold.ledger.open(session, project: sighting.project ?? "", at: fold.draft.at)
        let folder = fold.ledger.sessions[session]?.project ?? ""
        var hints = sighting.hints
        hints.folder = hints.folder ?? Line.folderName(folder)
        for reading in Ledger.readings(hints) { _ = fold.ledger.relabel(session, reading) }
        fold.add(.appeared(NodeSeed(kind: .session, project: ProjectID(folder), hints: hints)), on: Nodes.session(session))
    }

    /// C2 clear: the old node gets ended and linked(becomes, "cleared") to the session that starts in its process.
    static func linkClear(_ context: Context, _ side: ClearNote.Side, _ fold: inout Fold) {
        let pid = fold.ledger.sessions[context.session]?.launch.pid
        let note = ClearNote(side: side, session: context.session, pid: pid, cwd: context.hook.cwd)
        guard let pair = fold.ledger.pairClear(note) else { return }
        fold.add(.linked(to: Nodes.session(pair.new), .becomes, note: "cleared"), on: Nodes.session(pair.old))
    }

    /// C2 resume with a new id, and fork: linked(becomes) from the session whose message UUIDs the new transcript starts with.
    static func linkCopy(_ context: Context, note: String, _ fold: inout Fold) {
        guard let uuid = context.hook.firstUUID else { return }
        fold.ledger.noteFirstUUID(uuid, of: context.session)
        guard let source = fold.ledger.source(startingWith: uuid, excluding: context.session) else { return }
        fold.add(.linked(to: context.node, .becomes, note: note), on: Nodes.session(source))
    }

    // MARK: - Turn rows

    static func promptSubmitted(_ context: Context, _ fold: inout Fold) {
        let prompt = context.hook.prompt
        guard context.hook.isTaskNotification else {
            let start = TurnStart(summary: Line.first(prompt), hash: SHA1.hex(prompt))
            return fold.add(.turnStarted(start), on: actor(context, fold))
        }
        // Decision 9.11: a subagent's result starts a turn, but it is not a person's prompt.
        let summary = Line.tagged("summary", in: prompt).map { Line.first($0) } ?? "Subagent finished"
        let task = Line.tagged("task-id", in: prompt)
        let from = task.flatMap { fold.ledger.agents[$0] == nil ? nil : Nodes.subagent($0) }
        fold.add(.turnStarted(TurnStart(summary: summary, from: from)), on: actor(context, fold))
    }

    static func turnStopped(_ context: Context, _ fold: inout Fold) {
        endTurn(context, .ok, &fold)
        guard let wake = earliestWake(context.hook.body["session_crons"]) else { return }
        fold.add(.slept(Wake(at: wake)), on: actor(context, fold))
    }

    static func turnFailed(_ context: Context, _ fold: inout Fold) {
        endTurn(context, .failed(context.hook.body.text("error") ?? "failed"), &fold)
    }

    static func endTurn(_ context: Context, _ end: TurnEnd, _ fold: inout Fold) {
        let agent = context.hook.agentKey
        fold.ledger.sessions[context.session]?.openCalls.removeAll { $0.shape.agent == agent }
        fold.add(.turnEnded(end), on: actor(context, fold))
    }

    /// Decision 9.8: the earliest pending run of the Stop payload, from milliseconds.
    static func earliestWake(_ crons: JSONValue?) -> Date? {
        let times = crons?.array?.compactMap { $0["next_fire_at"]?.number } ?? []
        return times.min().map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    // MARK: - Tool rows

    static func shape(of hook: Hook) -> CallShape {
        CallShape(tool: hook.toolName, input: hook.toolInput, agent: hook.agentKey)
    }

    /// The call as people read it. `by` names the subagent that made it.
    static func call(_ id: String, _ context: Context, _ fold: Fold) -> ToolCall {
        let made = ToolTable.call(id: id, tool: context.hook.toolName, input: context.hook.toolInput)
        return context.hook.agent == nil ? made : made.made(by: actor(context, fold))
    }

    static func toolStarted(_ context: Context, _ fold: inout Fold) {
        let hook = context.hook
        guard let id = hook.toolUseID else { return unknownHook(context, &fold) }
        fold.ledger.addOpenCall(OpenCall(id: id, shape: shape(of: hook)), in: context.session)
        let node = actor(context, fold)
        fold.add(.toolStarted(call(id, context, fold)), on: node)
        guard hook.toolName == "SendMessage" else { return }
        fold.add(.messageSent(messageEnd(hook.toolInput, fold.ledger)), on: node)
    }

    static func toolSucceeded(_ context: Context, _ fold: inout Fold) {
        let hook = context.hook
        guard let id = hook.toolUseID else { return unknownHook(context, &fold) }
        let opened = fold.ledger.closeCall(id, in: context.session)
        let node = actor(context, fold)
        let response = hook.body["tool_response"]
        fold.add(.toolEnded(ToolCallID(id), .ok(ToolTable.outcome(response))), on: node)
        guard hook.toolName == "SendMessage", refused(response) else { return }
        let input = hook.body["tool_input"] ?? opened?.shape.input ?? .object([:])
        fold.add(.messageRefused(messageEnd(input, fold.ledger)), on: node)
    }

    static func toolFailed(_ context: Context, _ fold: inout Fold) {
        let hook = context.hook
        guard let id = hook.toolUseID else { return unknownHook(context, &fold) }
        _ = fold.ledger.closeCall(id, in: context.session)
        let reason = Line.first(hook.body.text("error") ?? "failed")
        fold.add(.toolEnded(ToolCallID(id), .failed(reason)), on: actor(context, fold))
    }

    static func permissionRequested(_ context: Context, _ fold: inout Fold) {
        let hook = context.hook
        let paired = fold.ledger.pair(shape(of: hook), in: context.session)
        let callID = paired ?? "request-" + EventKey.hashed([fold.draft.base])
        let permission = Nodes.permission(callID)
        let blocker = blocker(call(callID, context, fold), permission, hook)
        fold.draft.add(.blocked(blocker), on: actor(context, fold), key: "tool:" + callID)
        fold.ledger.sessions[context.session]?.holds[hook.agentKey] = permission
        fold.draft.held = permission
    }

    static func blocker(_ call: ToolCall, _ permission: PermissionID, _ hook: Hook) -> Blocker {
        switch call.tool {
        case "AskUserQuestion": .question(call)
        case "ExitPlanMode": .plan(call)
        default: .permission(PermissionRequest(id: permission, call: call, suggestion: firstRule(hook), input: hook.toolInput.compact))
        }
    }

    /// Decision 9.5: allowAlways builds on the first suggestion of type addRules.
    static func firstRule(_ hook: Hook) -> String? {
        hook.body["permission_suggestions"]?.array?.first { $0.text("type") == "addRules" }?.compact
    }

    // MARK: - Message rows (C3)

    /// The sender end of a message. One adapter reads the target, so a renamed field still pairs by hash.
    static func messageEnd(_ input: JSONValue, _ ledger: Ledger) -> MessageEnd {
        let text = input.text("message") ?? input.text("content") ?? ""
        let target = input.text("to") ?? input.text("recipient")
        let peer = target.flatMap { ledger.names[$0] }.map(Nodes.session)
        return MessageEnd(hash: SHA1.hex(text), summary: Line.first(input.text("summary") ?? text), peer: peer)
    }

    static func refused(_ response: JSONValue?) -> Bool {
        if response?["success"]?.bool == false { return true }
        let text = response?.string ?? response?.text("message") ?? ""
        return text.hasPrefix("Not sent") || text.hasPrefix("Not delivered")
    }

    // MARK: - Agent rows

    static func subagentStarted(_ context: Context, _ fold: inout Fold) {
        guard let agent = context.hook.agent, fold.ledger.agents[agent] == nil else { return }
        appearAgent(context, agent, &fold)
    }

    /// Decision 9.11: an internal agent stops with no start. Only a known subagent ends.
    static func subagentStopped(_ context: Context, _ fold: inout Fold) {
        guard let agent = context.hook.agent, let record = fold.ledger.agents[agent], !record.ended else { return }
        fold.ledger.agents[agent]?.ended = true
        fold.ledger.agents[agent]?.transcript = context.hook.body.text("agent_transcript_path")
        fold.add(.ended, on: Nodes.subagent(agent))
    }

    /// Decision 9.13: teammates are not in this build. The row follows the spec on a synthetic payload.
    static func teammateIdle(_ context: Context, _ fold: inout Fold) {
        let body = context.hook.body
        guard let id = body.text("teammate_name") ?? body.text("teammate_id") ?? context.hook.agent else { return }
        let node = Nodes.teammate(id)
        if fold.ledger.agents[id] == nil {
            fold.ledger.agents[id] = AgentRecord(session: context.session, kind: .teammate)
            let project = ProjectID(fold.ledger.sessions[context.session]?.project ?? "")
            fold.add(.appeared(NodeSeed(kind: .teammate, project: project, owner: context.node, hints: NameHints(agent: id))), on: node)
        }
        fold.add(.turnEnded(.ok), on: node)
    }

    // MARK: - Reading rows

    static func countTask(_ context: Context, done: Bool, _ fold: inout Fold) {
        let task = context.hook.body.text("task_id") ?? fold.draft.base
        fold.ledger.sessions[context.session]?.tasksCreated.insert(task)
        if done { fold.ledger.sessions[context.session]?.tasksDone.insert(task) }
        guard let record = fold.ledger.sessions[context.session] else { return }
        let progress = TaskProgress(done: record.tasksDone.count, total: record.tasksCreated.count)
        fold.add(.measured(.tasks(progress)), on: context.node)
    }

    static func folderChanged(_ context: Context, _ fold: inout Fold) {
        guard let folder = context.hook.body.text("new_cwd") else { return }
        fold.add(.measured(.folder(folder)), on: context.node)
    }

    static func unknownHook(_ context: Context, _ fold: inout Fold) {
        fold.add(.unknown(name: context.hook.name, payload: context.hook.raw), on: actor(context, fold))
    }
}

// MARK: - Transcript rows (C4)

extension Mapping {
    /// The input a transcript row works on.
    struct LineContext: Sendable {
        let line: TranscriptLine
        let session: String
        let node: NodeID
    }

    typealias LineRow = @Sendable (LineContext, inout Fold) -> Void

    static let titleTypes: Set<String> = ["custom-title", "agent-name", "ai-title"]

    static let lineRows: [String: LineRow] = [
        "assistant": usage,
        "user": peerMessage,
        "custom-title": { context, fold in titled(context, Reading.name, &fold) },
        "agent-name": { context, fold in titled(context, Reading.agentName, &fold) },
        "ai-title": { context, fold in titled(context, Reading.title, &fold) },
    ]

    static func transcript(_ batch: TranscriptBatch, _ ledger: inout Ledger) -> [Draft] {
        let file = batch.file
        guard ledger.presence(file.session) != .ended else { return [] }
        let first = batch.lines.first?.at ?? batch.modified
        var node: NodeID?
        var announced = false
        let opening = Fold.run(&ledger, Draft(base: "file:" + EventKey.hashed([file.path, moment(first)]),
                                              home: Nodes.session(file.session), at: first)) { fold in
            announced = file.agent == nil && admitFile(batch, &fold)
            if file.agent == nil { noteTranscript(file.path, of: file.session, &fold) }
            node = fileNode(batch, &fold)
        }
        guard let node else { return [opening] }
        noteFirstMessage(batch, &ledger)
        // The seed of an announced session already carries the names of this read.
        let rows = opening.fresh ? batch.lines.filter { !titleTypes.contains($0.type) } : batch.lines
        let lines = rows.map { line in
            Fold.run(&ledger, Draft(base: lineKey(line, file), home: node, at: line.at ?? batch.modified)) { fold in
                lineRows[line.type]?(LineContext(line: line, session: file.session, node: node), &fold)
            }
        }
        let last = batch.lines.compactMap(\.at).max() ?? batch.modified
        let seen = ledger.sessions[file.session]?.lastSeen ?? last
        ledger.sessions[file.session]?.lastSeen = max(seen, last)
        guard announced, !batch.live else { return [opening] + lines }
        let closing = Fold.run(&ledger, Draft(base: "file:" + EventKey.hashed([file.path, moment(last)]), home: node, at: last)) {
            vanish(file.session, &$0)
        }
        return [opening] + lines + [closing]
    }

    /// C2 without hooks: a new or growing transcript announces its session. At start, a transcript of a
    /// session no other source saw is history, so the session appears and vanishes: dormant, resumable.
    static func admitFile(_ batch: TranscriptBatch, _ fold: inout Fold) -> Bool {
        let session = batch.file.session
        let sighting = Sighting(project: batch.lines.lazy.compactMap(\.cwd).first, hints: fileHints(batch))
        switch fold.ledger.presence(session) {
        case nil:
            fold.draft.fresh = true
            announce(session, sighting, &fold)
            return true
        case .gone where batch.live && hasNewMessage(batch, after: fold.ledger.sessions[session]?.goneAt):
            fold.draft.fresh = true
            announce(session, sighting, &fold)
            return false
        default:
            return false
        }
    }

    /// Lines written after a session ended, such as its title at exit, do not bring it back.
    static func hasNewMessage(_ batch: TranscriptBatch, after gone: Date?) -> Bool {
        batch.lines.contains { $0.isMessage && ($0.at ?? .distantPast) > (gone ?? .distantPast) }
    }

    static func fileHints(_ batch: TranscriptBatch) -> NameHints {
        let titled = { (type: String) in batch.lines.last { $0.type == type }?.title }
        return NameHints(chosen: titled("custom-title"), agent: titled("agent-name"), title: titled("ai-title"))
    }

    /// The node a transcript's lines belong to. A subagent's file announces its subagent while the session runs.
    static func fileNode(_ batch: TranscriptBatch, _ fold: inout Fold) -> NodeID? {
        let session = batch.file.session
        guard let agent = batch.file.agent else { return Nodes.session(session) }
        if let record = fold.ledger.agents[agent] { return record.ended ? nil : Nodes.subagent(agent) }
        guard batch.live, fold.ledger.presence(session) == .live else { return nil }
        announceAgent(AgentSighting(id: agent, session: session, title: "subagent"), &fold)
        return Nodes.subagent(agent)
    }

    static func noteFirstMessage(_ batch: TranscriptBatch, _ ledger: inout Ledger) {
        guard batch.fromStart, batch.file.agent == nil, let uuid = batch.lines.first(where: \.isMessage)?.uuid else { return }
        ledger.noteFirstUUID(uuid, of: batch.file.session)
    }

    static func lineKey(_ line: TranscriptLine, _ file: TranscriptPath) -> String {
        if let uuid = line.uuid { return "line:" + uuid }
        return "line:" + EventKey.hashed([file.session, line.type, line.title ?? "", line.at.map(moment) ?? ""])
    }

    static func moment(_ date: Date) -> String {
        String(Int64((date.timeIntervalSince1970 * 1000).rounded()))
    }

    /// measured(.tokens) and measured(.model). Claude Code repeats a message's usage on each of its lines.
    static func usage(_ context: LineContext, _ fold: inout Fold) {
        let line = context.line
        guard let tokens = line.usage, let id = line.messageID, line.model != "<synthetic>",
              fold.ledger.lastMessages[context.node] != id else { return }
        fold.ledger.lastMessages[context.node] = id
        fold.draft.add(.measured(.tokens(tokens)), on: context.node, key: "msg:" + id)
        guard let model = line.model, fold.ledger.models[context.node] != model else { return }
        fold.ledger.models[context.node] = model
        fold.draft.add(.measured(.model(model)), on: context.node, key: "msg:" + id)
    }

    /// C3 receiver end: a message from another session, with the sender found by its socket or its name.
    static func peerMessage(_ context: LineContext, _ fold: inout Fold) {
        let line = context.line
        guard line.isPeerMessage else { return }
        let text = line.peerText
        let socket = line.origin?.text("from").map { String($0.dropFirst("uds:".count)) }
        let pid = socket.flatMap { PID.parse(URL(filePath: $0).deletingPathExtension().lastPathComponent) }
        let sender = pid.flatMap { fold.ledger.pids[$0] } ?? line.origin?.text("name").flatMap { fold.ledger.names[$0] }
        let end = MessageEnd(hash: SHA1.hex(text), summary: Line.first(text), peer: sender.map(Nodes.session))
        fold.add(.messageReceived(end), on: context.node)
    }

    /// Decision 9.9 with C-1: each title line is its own reading. The Namer picks among them.
    static func titled(_ context: LineContext, _ reading: (String) -> Reading, _ fold: inout Fold) {
        guard let title = context.line.title else { return }
        fold.draft = Draft(base: "title:" + EventKey.hashed([context.session, context.line.type, title]),
                           home: Nodes.session(context.session), at: fold.draft.at)
        label(context.session, reading(title), &fold)
    }
}

// MARK: - Socket and roster rows

extension Mapping {
    /// C2 without hooks: a socket file for an unknown session announces it. Its PID gone, it vanishes.
    static func sockets(_ change: SocketChange, _ ledger: inout Ledger) -> [Draft] {
        let appeared = change.appeared.map { socket($0, at: change.at, &ledger) }
        let gone = change.gone.map { pid in
            Fold.run(&ledger, Draft(base: "pid:\(pid):" + moment(change.at), home: Nodes.core, at: change.at)) { fold in
                // The PID keeps its session, so a message read after its sender exited still names the sender.
                guard let session = fold.ledger.pids[pid], fold.ledger.presence(session) == .live else { return }
                fold.draft.home = Nodes.session(session)
                vanish(session, &fold)
            }
        }
        return appeared + gone
    }

    static func socket(_ sighting: SocketSighting, at: Date, _ ledger: inout Ledger) -> Draft {
        let session = sighting.file?.sessionId
        let draft = Draft(base: "sock:\(sighting.pid):\(session ?? "")", home: session.map(Nodes.session) ?? Nodes.core, at: at)
        return Fold.run(&ledger, draft) { fold in
            guard let file = sighting.file, let session else { return }
            let presence = fold.ledger.presence(session)
            guard presence != .ended else { return }
            if presence != .live {
                announce(session, Sighting(project: file.cwd, hints: NameHints(agent: file.name)), &fold)
            }
            notePID(sighting.pid, of: session, &fold)
            fold.ledger.sessions[session]?.launch.socket = sighting.path
        }
    }

    /// Roster entry for a background session: appeared when unknown, its name. A failed one vanished.
    static func roster(_ entries: [RosterEntry], at: Date, _ ledger: inout Ledger) -> [Draft] {
        entries.filter { $0.kind == "background" }.map { entry in
            let base = "roster:" + EventKey.hashed([entry.session, entry.name ?? "", String(entry.failed)])
            return Fold.run(&ledger, Draft(base: base, home: Nodes.session(entry.session), at: at)) { fold in
                rosterEntry(entry, &fold)
            }
        }
    }

    static func rosterEntry(_ entry: RosterEntry, _ fold: inout Fold) {
        let presence = fold.ledger.presence(entry.session)
        guard presence != .ended, !(presence == .gone && entry.failed) else { return }
        if presence == .live, let name = entry.name {
            label(entry.session, .agentName(name), &fold)
        } else if presence != .live {
            announce(entry.session, Sighting(project: entry.cwd, hints: NameHints(agent: entry.name)), &fold)
        }
        if let pid = entry.pid { notePID(pid, of: entry.session, &fold) }
        guard entry.failed else { return }
        vanish(entry.session, &fold)
    }
}

// MARK: - Settings rows

extension Mapping {
    /// settings.json changed or the hook server bound: providerChanged and agentNotifies, each when it changes.
    static func link(_ facts: LinkFacts, after previous: LinkFacts?, at: Date) -> [Event] {
        var draft = Draft(base: "link:" + EventKey.hashed([facts.link.rawValue, String(facts.notifies), moment(at)]), home: Nodes.core, at: at)
        if previous?.link != facts.link { draft.add(.providerChanged(facts.link.rawValue), on: Nodes.core) }
        if previous?.notifies != facts.notifies { draft.add(.agentNotifies(facts.notifies), on: Nodes.core) }
        return draft.events
    }

    /// Decision 9.17: the provider's first scan is done. The runtime absorbs it.
    static func caughtUp(at: Date) -> [Event] {
        var draft = Draft(base: "scan:" + moment(at), home: Nodes.core, at: at)
        draft.add(.lifecycle(.caughtUp), on: Nodes.core)
        return draft.events
    }
}

/// Replays recorded hook payloads through the mapping table, in order, with their recorded times.
/// The hook server feeds the same table with live payloads.
public struct HookMapper: Sendable {
    var ledger = Ledger()

    public init() {}

    /// The events of one payload. A payload that is not a hook maps to nothing.
    public mutating func map(_ payload: Data, at: Date, route: HookRoute = .http) -> [Event] {
        guard let hook = Hook(raw: payload, at: at, route: route) else { return [] }
        return Mapping.map(hook, &ledger).events
    }
}
