import Foundation
import HaloKit

/// The whole knowledge of Claude Code that reaches the core (§ Mapping to events).
/// Each row is a pure function: one input and the ledger in, zero or more events out. No I/O, no clock.
enum Mapping {
    /// The input a hook row works on.
    struct Context: Sendable {
        let hook: Hook
        let session: String
        var node: NodeID { Nodes.session(session) }
    }

    typealias HookRow = @Sendable (Context, inout Ledger, inout Draft) -> Void

    static let hookRows: [String: HookRow] = [
        "SessionStart": sessionStarted,
        "SessionEnd": sessionEnded,
        "UserPromptSubmit": promptSubmitted,
        "PreToolUse": toolStarted,
        "PostToolUse": toolSucceeded,
        "PostToolUseFailure": toolFailed,
        "PermissionRequest": permissionRequested,
        "PermissionDenied": { _, _, _ in },     // the release step already sent unblocked
        "Stop": turnStopped,
        "StopFailure": turnFailed,
        "Interrupt": { context, ledger, draft in endTurn(context, .interrupted, &ledger, &draft) },
        "SubagentStart": subagentStarted,
        "SubagentStop": subagentStopped,
        "TeammateIdle": teammateIdle,
        "TaskCreated": { context, ledger, draft in countTask(context, done: false, &ledger, &draft) },
        "TaskCompleted": { context, ledger, draft in countTask(context, done: true, &ledger, &draft) },
        "PreCompact": { context, _, draft in draft.add(.measured(.compacting(true)), on: context.node) },
        "PostCompact": { context, _, draft in draft.add(.measured(.compacting(false)), on: context.node) },
        "CwdChanged": folderChanged,
    ]

    /// Hooks that name an agent but must not announce it on their own.
    static let agentHooks: Set<String> = ["SubagentStart", "SubagentStop", "TeammateIdle"]

    /// Hooks that report a wait Claude Code already shows. They never end a block.
    static let reportOnlyHooks: Set<String> = ["Notification"]

    static func map(_ hook: Hook, _ ledger: inout Ledger) -> Draft {
        let home = hook.agent.map(Nodes.subagent) ?? hook.session.map(Nodes.session) ?? Nodes.core
        var draft = Draft(base: EventKey.base(hook), home: home, at: hook.at)
        guard let session = hook.session else {
            draft.add(.unknown(name: hook.name, payload: hook.raw), on: Nodes.core)
            return draft
        }
        guard ledger.presence(session) != .ended else { return draft }
        let context = Context(hook: hook, session: session)
        release(context, &ledger, &draft)
        guard admitSession(context, &ledger, &draft), admitAgent(context, &ledger, &draft) else { return draft }
        let row = hookRows[hook.name] ?? unknownHook
        row(context, &ledger, &draft)
        ledger.sessions[session]?.lastSeen = hook.at
        return draft
    }

    // MARK: - Steps before every row

    /// Decision 9.4: a blocked agent gets unblocked before the next hook of the same session and agent maps.
    static func release(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let hook = context.hook
        guard !reportOnlyHooks.contains(hook.name),
              let held = ledger.sessions[context.session]?.holds.removeValue(forKey: hook.agentKey) else { return }
        draft.add(.unblocked, on: ledger.node(session: context.session, agent: hook.agentKey))
        draft.released.append(held)
    }

    /// Announces an unknown session, and again a session that vanished. False drops the hook.
    static func admitSession(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) -> Bool {
        let hook = context.hook
        let ending = hook.name == "SessionEnd"
        switch ledger.presence(context.session) {
        case nil:
            guard !ending else { return false }
            draft.fresh = true
            appear(context, &ledger, &draft)
        case .gone:
            guard !ending || hook.body.text("reason") == "clear" else { return false }
            if !ending { appear(context, &ledger, &draft) }
        case .live, .ended:
            break
        }
        note(context, &ledger, &draft)
        return true
    }

    static func appear(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let hook = context.hook
        let title = hook.body.text("session_title")
        let prompt = hook.name == "UserPromptSubmit" && !hook.isTaskNotification ? Line.first(hook.prompt) : nil
        ledger.open(context.session, project: hook.cwd ?? "", at: hook.at)
        if let title { _ = ledger.rename(context.session, to: title, rank: 2) }
        let hints = NameHints(title: title, prompt: prompt, folder: Line.folderName(hook.cwd))
        let project = ledger.sessions[context.session]?.project ?? ""
        draft.add(.appeared(NodeSeed(kind: .session, project: ProjectID(project), hints: hints)), on: context.node)
    }

    /// Keeps what every hook tells about its session: the transcript path and the current name.
    static func note(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let hook = context.hook
        if let path = hook.body.text("transcript_path") { ledger.sessions[context.session]?.transcript = path }
        guard !draft.fresh, let title = hook.body.text("session_title"),
              ledger.rename(context.session, to: title, rank: 2) else { return }
        draft.add(.measured(.name(title)), on: context.node)
    }

    /// Announces a subagent the first time one of its hooks arrives. False drops a hook of an agent that ended.
    static func admitAgent(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) -> Bool {
        guard let agent = context.hook.agent, !agentHooks.contains(context.hook.name) else { return true }
        guard let record = ledger.agents[agent] else {
            appearAgent(context, agent, &ledger, &draft)
            return true
        }
        return !record.ended
    }

    /// A subagent appears working: it exists only to run its task.
    static func appearAgent(_ context: Context, _ agent: String, _ ledger: inout Ledger, _ draft: inout Draft) {
        let launch = ledger.newestOpenCall(context.session, tool: "Agent")?.input.text("description")
        let title = launch ?? context.hook.body.text("agent_type") ?? "subagent"
        announceAgent(agent, of: context.session, title: title, &ledger, &draft)
    }

    static func announceAgent(_ agent: String, of session: String, title: String, _ ledger: inout Ledger, _ draft: inout Draft) {
        let project = ledger.sessions[session]?.project ?? ""
        ledger.agents[agent] = AgentRecord(session: session, kind: .subagent)
        let hints = NameHints(title: title)
        let seed = NodeSeed(kind: .subagent, project: ProjectID(project), owner: Nodes.session(session), hints: hints)
        let node = Nodes.subagent(agent)
        draft.add(.appeared(seed), on: node)
        draft.add(.turnStarted(TurnStart(summary: title)), on: node)
    }

    /// The node that made the hook: the session, or the subagent that runs inside it.
    static func actor(_ context: Context, _ ledger: Ledger) -> NodeID {
        ledger.node(session: context.session, agent: context.hook.agentKey)
    }

    // MARK: - Session rows

    static func sessionStarted(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let hook = context.hook
        if let launch = hook.launch { remember(launch, of: context.session, &ledger) }
        switch hook.body.text("source") {
        case "compact": draft.add(.measured(.compacting(false)), on: context.node)
        case "clear": linkClear(context, .started, &ledger, &draft)
        case "fork": linkCopy(context, note: "fork", &ledger, &draft)
        case "resume" where draft.fresh: linkCopy(context, note: "resumed", &ledger, &draft)
        default: break
        }
    }

    static func remember(_ launch: Launch, of session: String, _ ledger: inout Ledger) {
        ledger.sessions[session]?.launch = launch
        if let pid = launch.pid { ledger.pids[pid] = session }
    }

    static func sessionEnded(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        guard context.hook.body.text("reason") == "clear" else { return vanish(context.session, &ledger, &draft) }
        releaseAll(context.session, &ledger, &draft)
        ledger.sessions[context.session]?.presence = .ended
        draft.add(.ended, on: context.node)
        linkClear(context, .ended, &ledger, &draft)
    }

    /// Decision 9.4 for a session that goes: every agent it blocked gets unblocked first.
    static func releaseAll(_ session: String, _ ledger: inout Ledger, _ draft: inout Draft) {
        for (agent, held) in (ledger.sessions[session]?.holds ?? [:]).sorted(by: { $0.key < $1.key }) {
            draft.add(.unblocked, on: ledger.node(session: session, agent: agent))
            draft.released.append(held)
        }
        ledger.sessions[session]?.holds = [:]
        ledger.sessions[session]?.openCalls = []
    }

    /// Its process is gone. It stays resumable.
    static func vanish(_ session: String, _ ledger: inout Ledger, _ draft: inout Draft) {
        releaseAll(session, &ledger, &draft)
        ledger.sessions[session]?.presence = .gone
        ledger.sessions[session]?.goneAt = draft.at
        draft.add(.vanished, on: Nodes.session(session))
    }

    /// Announces a session that a file, a socket or the roster found.
    static func announce(_ session: String, project: String?, hints: NameHints, _ ledger: inout Ledger, _ draft: inout Draft) {
        ledger.open(session, project: project ?? "", at: draft.at)
        let folder = ledger.sessions[session]?.project ?? ""
        var named = hints
        named.folder = named.folder ?? Line.folderName(folder)
        draft.add(.appeared(NodeSeed(kind: .session, project: ProjectID(folder), hints: named)), on: Nodes.session(session))
    }

    /// C2 clear: the old node gets ended and linked(becomes, "cleared") to the session that starts in its process.
    static func linkClear(_ context: Context, _ side: ClearNote.Side, _ ledger: inout Ledger, _ draft: inout Draft) {
        let pid = ledger.sessions[context.session]?.launch.pid
        let note = ClearNote(side: side, session: context.session, pid: pid, cwd: context.hook.cwd)
        guard let pair = ledger.pairClear(note) else { return }
        draft.add(.linked(to: Nodes.session(pair.new), .becomes, note: "cleared"), on: Nodes.session(pair.old))
    }

    /// C2 resume with a new id, and fork: linked(becomes) from the session whose message UUIDs the new transcript starts with.
    static func linkCopy(_ context: Context, note: String, _ ledger: inout Ledger, _ draft: inout Draft) {
        guard let uuid = context.hook.firstUUID else { return }
        ledger.noteFirstUUID(uuid, of: context.session)
        guard let source = ledger.source(startingWith: uuid, excluding: context.session) else { return }
        draft.add(.linked(to: context.node, .becomes, note: note), on: Nodes.session(source))
    }

    // MARK: - Turn rows

    static func promptSubmitted(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let prompt = context.hook.prompt
        guard context.hook.isTaskNotification else {
            let start = TurnStart(summary: Line.first(prompt), hash: SHA1.hex(prompt))
            draft.add(.turnStarted(start), on: actor(context, ledger))
            return
        }
        // Decision 9.11: a subagent's result starts a turn, but it is not a person's prompt.
        let summary = Line.tagged("summary", in: prompt).map { Line.first($0) } ?? "Subagent finished"
        let task = Line.tagged("task-id", in: prompt)
        let from = task.flatMap { ledger.agents[$0] == nil ? nil : Nodes.subagent($0) }
        draft.add(.turnStarted(TurnStart(summary: summary, from: from)), on: actor(context, ledger))
    }

    static func turnStopped(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        endTurn(context, .ok, &ledger, &draft)
        guard let wake = earliestWake(context.hook.body["session_crons"]) else { return }
        draft.add(.slept(Wake(at: wake)), on: actor(context, ledger))
    }

    static func turnFailed(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let reason = context.hook.body.text("error") ?? "failed"
        endTurn(context, .failed(reason), &ledger, &draft)
    }

    static func endTurn(_ context: Context, _ end: TurnEnd, _ ledger: inout Ledger, _ draft: inout Draft) {
        let agent = context.hook.agentKey
        ledger.sessions[context.session]?.openCalls.removeAll { $0.agent == agent }
        draft.add(.turnEnded(end), on: actor(context, ledger))
    }

    /// Decision 9.8: the earliest pending run of the Stop payload, from milliseconds.
    static func earliestWake(_ crons: JSONValue?) -> Date? {
        let times = crons?.array?.compactMap { $0["next_fire_at"]?.number } ?? []
        return times.min().map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    // MARK: - Tool rows

    static func toolStarted(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let hook = context.hook
        guard let id = hook.toolUseID else { return unknownHook(context, &ledger, &draft) }
        ledger.addOpenCall(OpenCall(id: id, tool: hook.toolName, input: hook.toolInput, agent: hook.agentKey), in: context.session)
        let node = actor(context, ledger)
        let by = hook.agent == nil ? nil : node
        draft.add(.toolStarted(ToolTable.call(id: id, tool: hook.toolName, input: hook.toolInput, by: by)), on: node)
        guard hook.toolName == "SendMessage" else { return }
        draft.add(.messageSent(messageEnd(hook.toolInput, ledger)), on: node)
    }

    static func toolSucceeded(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let hook = context.hook
        guard let id = hook.toolUseID else { return unknownHook(context, &ledger, &draft) }
        let opened = ledger.closeCall(id, in: context.session)
        let node = actor(context, ledger)
        let response = hook.body["tool_response"]
        draft.add(.toolEnded(ToolCallID(id), .ok(ToolTable.outcome(response))), on: node)
        guard hook.toolName == "SendMessage", refused(response) else { return }
        let input = hook.body["tool_input"] ?? opened?.input ?? .object([:])
        draft.add(.messageRefused(messageEnd(input, ledger)), on: node)
    }

    static func toolFailed(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let hook = context.hook
        guard let id = hook.toolUseID else { return unknownHook(context, &ledger, &draft) }
        _ = ledger.closeCall(id, in: context.session)
        let reason = Line.first(hook.body.text("error") ?? "failed")
        draft.add(.toolEnded(ToolCallID(id), .failed(reason)), on: actor(context, ledger))
    }

    static func permissionRequested(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let hook = context.hook
        let paired = ledger.pair(context.session, agent: hook.agentKey, tool: hook.toolName, input: hook.toolInput)
        let callID = paired ?? "request-" + EventKey.hashed([draft.base])
        let node = actor(context, ledger)
        let call = ToolTable.call(id: callID, tool: hook.toolName, input: hook.toolInput, by: hook.agent == nil ? nil : node)
        let permission = Nodes.permission(callID)
        draft.add(.blocked(blocker(call, permission, hook)), on: node, key: "tool:" + callID)
        ledger.sessions[context.session]?.holds[hook.agentKey] = permission
        draft.held = permission
    }

    static func blocker(_ call: ToolCall, _ permission: PermissionID, _ hook: Hook) -> Blocker {
        switch call.tool {
        case "AskUserQuestion": .question(call)
        case "ExitPlanMode": .plan(call)
        default: .permission(PermissionRequest(id: permission, call: call, suggestion: firstRule(hook)))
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

    static func subagentStarted(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        guard let agent = context.hook.agent, ledger.agents[agent] == nil else { return }
        appearAgent(context, agent, &ledger, &draft)
    }

    /// Decision 9.11: an internal agent stops with no start. Only a known subagent ends.
    static func subagentStopped(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        guard let agent = context.hook.agent, let record = ledger.agents[agent], !record.ended else { return }
        ledger.agents[agent]?.ended = true
        ledger.agents[agent]?.transcript = context.hook.body.text("agent_transcript_path")
        draft.add(.ended, on: Nodes.subagent(agent))
    }

    /// Decision 9.13: teammates are not in this build. The row follows the spec on a synthetic payload.
    static func teammateIdle(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        let body = context.hook.body
        guard let id = body.text("teammate_name") ?? body.text("teammate_id") ?? context.hook.agent else { return }
        let node = Nodes.teammate(id)
        if ledger.agents[id] == nil {
            ledger.agents[id] = AgentRecord(session: context.session, kind: .teammate)
            let project = ledger.sessions[context.session]?.project ?? ""
            let seed = NodeSeed(kind: .teammate, project: ProjectID(project), owner: context.node, hints: NameHints(title: id))
            draft.add(.appeared(seed), on: node)
        }
        draft.add(.turnEnded(.ok), on: node)
    }

    // MARK: - Reading rows

    static func countTask(_ context: Context, done: Bool, _ ledger: inout Ledger, _ draft: inout Draft) {
        let task = context.hook.body.text("task_id") ?? draft.base
        ledger.sessions[context.session]?.tasksCreated.insert(task)
        if done { ledger.sessions[context.session]?.tasksDone.insert(task) }
        guard let record = ledger.sessions[context.session] else { return }
        let progress = TaskProgress(done: record.tasksDone.count, total: record.tasksCreated.count)
        draft.add(.measured(.tasks(progress)), on: context.node)
    }

    static func folderChanged(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        guard let folder = context.hook.body.text("new_cwd") else { return }
        draft.add(.measured(.folder(folder)), on: context.node)
    }

    static func unknownHook(_ context: Context, _ ledger: inout Ledger, _ draft: inout Draft) {
        draft.add(.unknown(name: context.hook.name, payload: context.hook.raw), on: actor(context, ledger))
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

    typealias LineRow = @Sendable (LineContext, inout Ledger, inout Draft) -> Void

    static let lineRows: [String: LineRow] = [
        "assistant": usage,
        "user": peerMessage,
        "custom-title": { context, ledger, draft in title(context, rank: 3, &ledger, &draft) },
        "agent-name": { context, ledger, draft in title(context, rank: 2, &ledger, &draft) },
        "ai-title": { context, ledger, draft in title(context, rank: 1, &ledger, &draft) },
    ]

    static func transcript(_ batch: TranscriptBatch, _ ledger: inout Ledger) -> [Draft] {
        let file = batch.file
        guard ledger.presence(file.session) != .ended else { return [] }
        var opening = Draft(base: "file:" + EventKey.hashed([file.path, moment(batch.lines.first?.at ?? batch.modified)]),
                            home: Nodes.session(file.session), at: batch.lines.first?.at ?? batch.modified)
        let announced = file.agent == nil && admitFile(batch, &ledger, &opening)
        guard let node = fileNode(batch, &ledger, &opening) else { return [opening] }
        noteFirstMessage(batch, &ledger)
        let lines = batch.lines.map { line in
            var draft = Draft(base: lineKey(line, file), home: node, at: line.at ?? batch.modified)
            lineRows[line.type]?(LineContext(line: line, session: file.session, node: node), &ledger, &draft)
            return draft
        }
        let last = batch.lines.compactMap(\.at).max() ?? batch.modified
        let seen = ledger.sessions[file.session]?.lastSeen ?? last
        ledger.sessions[file.session]?.lastSeen = max(seen, last)
        guard announced, !batch.live else { return [opening] + lines }
        var closing = Draft(base: "file:" + EventKey.hashed([file.path, moment(last)]), home: node, at: last)
        vanish(file.session, &ledger, &closing)
        return [opening] + lines + [closing]
    }

    /// C2 without hooks: a new or growing transcript announces its session. At start, a transcript of a
    /// session no other source saw is history, so the session appears and vanishes: dormant, resumable.
    static func admitFile(_ batch: TranscriptBatch, _ ledger: inout Ledger, _ draft: inout Draft) -> Bool {
        let session = batch.file.session
        switch ledger.presence(session) {
        case nil:
            announce(session, project: batch.lines.lazy.compactMap(\.cwd).first, hints: fileHints(batch), &ledger, &draft)
            for line in batch.lines { rank(line, of: session, &ledger) }
            return true
        case .gone where batch.live && hasNewMessage(batch, after: ledger.sessions[session]?.goneAt):
            announce(session, project: nil, hints: fileHints(batch), &ledger, &draft)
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
        return NameHints(chosen: titled("custom-title"), title: titled("agent-name") ?? titled("ai-title"))
    }

    static func rank(_ line: TranscriptLine, of session: String, _ ledger: inout Ledger) {
        let ranks = ["custom-title": 3, "agent-name": 2, "ai-title": 1]
        guard let rank = ranks[line.type], let title = line.title else { return }
        _ = ledger.rename(session, to: title, rank: rank)
    }

    /// The node a transcript's lines belong to. A subagent's file announces its subagent while the session runs.
    static func fileNode(_ batch: TranscriptBatch, _ ledger: inout Ledger, _ draft: inout Draft) -> NodeID? {
        let session = batch.file.session
        guard let agent = batch.file.agent else { return Nodes.session(session) }
        if let record = ledger.agents[agent] { return record.ended ? nil : Nodes.subagent(agent) }
        guard batch.live, ledger.presence(session) == .live else { return nil }
        announceAgent(agent, of: session, title: "subagent", &ledger, &draft)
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
    static func usage(_ context: LineContext, _ ledger: inout Ledger, _ draft: inout Draft) {
        let line = context.line
        guard let tokens = line.usage, let id = line.messageID, line.model != "<synthetic>",
              ledger.lastMessages[context.node] != id else { return }
        ledger.lastMessages[context.node] = id
        draft.add(.measured(.tokens(tokens)), on: context.node, key: "msg:" + id)
        guard let model = line.model, ledger.models[context.node] != model else { return }
        ledger.models[context.node] = model
        draft.add(.measured(.model(model)), on: context.node, key: "msg:" + id)
    }

    /// C3 receiver end: a message from another session, with the sender found by its socket or its name.
    static func peerMessage(_ context: LineContext, _ ledger: inout Ledger, _ draft: inout Draft) {
        let line = context.line
        guard line.isPeerMessage else { return }
        let text = line.peerText
        let socket = line.origin?.text("from").map { String($0.dropFirst("uds:".count)) }
        let pid = socket.flatMap { Int32(URL(filePath: $0).deletingPathExtension().lastPathComponent) }
        let sender = pid.flatMap { ledger.pids[$0] } ?? line.origin?.text("name").flatMap { ledger.names[$0] }
        let end = MessageEnd(hash: SHA1.hex(text), summary: Line.first(text), peer: sender.map(Nodes.session))
        draft.add(.messageReceived(end), on: context.node)
    }

    /// Decision 9.9: the person's name, then agent-name, then the AI title.
    static func title(_ context: LineContext, rank: Int, _ ledger: inout Ledger, _ draft: inout Draft) {
        guard let title = context.line.title, ledger.rename(context.session, to: title, rank: rank) else { return }
        let key = "title:" + EventKey.hashed([context.session, context.line.type, title])
        draft.add(.measured(.name(title)), on: Nodes.session(context.session), key: key)
    }
}

// MARK: - Socket and roster rows

extension Mapping {
    /// C2 without hooks: a socket file for an unknown session announces it. Its PID gone, it vanishes.
    static func sockets(_ change: SocketChange, _ ledger: inout Ledger) -> [Draft] {
        let appeared = change.appeared.map { socket($0, at: change.at, &ledger) }
        let gone = change.gone.map { pid in
            var draft = Draft(base: "pid:\(pid):" + moment(change.at), home: Nodes.core, at: change.at)
            // The PID keeps its session, so a message read after its sender exited still names the sender.
            if let session = ledger.pids[pid], ledger.presence(session) == .live {
                draft.home = Nodes.session(session)
                vanish(session, &ledger, &draft)
            }
            return draft
        }
        return appeared + gone
    }

    static func socket(_ sighting: SocketSighting, at: Date, _ ledger: inout Ledger) -> Draft {
        let session = sighting.file?.sessionId
        var draft = Draft(base: "sock:\(sighting.pid):\(session ?? "")", home: session.map(Nodes.session) ?? Nodes.core, at: at)
        guard let file = sighting.file, let session else { return draft }
        ledger.pids[sighting.pid] = session
        if ledger.presence(session) != .live, ledger.presence(session) != .ended {
            announce(session, project: file.cwd, hints: NameHints(title: file.name), &ledger, &draft)
            if let name = file.name { _ = ledger.rename(session, to: name, rank: 2) }
        }
        ledger.sessions[session]?.launch.pid = sighting.pid
        ledger.sessions[session]?.launch.socket = sighting.path
        return draft
    }

    /// Roster entry for a background session: appeared when unknown, measured(.name). A failed one vanished.
    static func roster(_ entries: [RosterEntry], at: Date, _ ledger: inout Ledger) -> [Draft] {
        entries.filter { $0.kind == "background" }.map { entry in
            var draft = Draft(base: "roster:" + EventKey.hashed([entry.session, entry.name ?? "", String(entry.failed)]),
                              home: Nodes.session(entry.session), at: at)
            rosterEntry(entry, &ledger, &draft)
            return draft
        }
    }

    static func rosterEntry(_ entry: RosterEntry, _ ledger: inout Ledger, _ draft: inout Draft) {
        let presence = ledger.presence(entry.session)
        guard presence != .ended, !(presence == .gone && entry.failed) else { return }
        if presence != .live {
            announce(entry.session, project: entry.cwd, hints: NameHints(title: entry.name), &ledger, &draft)
            if let name = entry.name { _ = ledger.rename(entry.session, to: name, rank: 2) }
        } else if let name = entry.name, ledger.rename(entry.session, to: name, rank: 2) {
            draft.add(.measured(.name(name)), on: Nodes.session(entry.session))
        }
        if let pid = entry.pid { ledger.pids[pid] = entry.session }
        guard entry.failed else { return }
        vanish(entry.session, &ledger, &draft)
    }
}

// MARK: - Settings rows

extension Mapping {
    /// settings.json changed or the hook server bound: providerChanged and agentNotifies, each when it changes.
    static func link(_ facts: LinkFacts, after previous: LinkFacts?, at: Date) -> [Event] {
        let moment = String(Int64((at.timeIntervalSince1970 * 1000).rounded()))
        var draft = Draft(base: "link:" + EventKey.hashed([facts.link.rawValue, String(facts.notifies), moment]), home: Nodes.core, at: at)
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
