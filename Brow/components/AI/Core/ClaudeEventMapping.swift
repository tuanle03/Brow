import Foundation

/// Turns decoded Claude Code hook events into the `AgentEvent`s the pure
/// `SessionState` reducer consumes. No I/O and no side effects; the waiting hook
/// connections stay in `ClaudeCodeStore`.
///
/// `AskUserQuestion` has no hook of its own: it arrives as a `PermissionRequest`
/// for a tool of that name.
enum ClaudeEventMapping {
    /// Maps one decoded Claude Code hook event to zero or more `AgentEvent`s.
    /// Returns `[]` for the ones that say nothing about a session's state.
    /// `askID` names the request in case the event is one.
    static func mapClaudeEvent(
        _ payload: ClaudeCodeIncomingEvent,
        context: AgentBridgeEnvelope.HookRuntimeContextDTO?,
        askID: String = UUID().uuidString
    ) -> [AgentEvent] {
        let events = sessionEvents(payload, context: context, askID: askID)
        guard let location = jumpTargetEvent(payload, context: context) else { return events }
        return events + [location]
    }

    /// Terminals move: a tmux session is attached elsewhere, a tab is closed and
    /// resumed. Every event that proves the session is alive refreshes where it
    /// lives, which also covers sessions Brow first meets mid-flight.
    /// `SessionStart` already carries its target; `SessionEnd` no longer needs one.
    private static func jumpTargetEvent(
        _ payload: ClaudeCodeIncomingEvent,
        context: AgentBridgeEnvelope.HookRuntimeContextDTO?
    ) -> AgentEvent? {
        let sessionID: String?
        let cwd: String?
        switch payload.event {
        case .userPromptSubmit(let p):  (sessionID, cwd) = (p.sessionID, p.cwd)
        case .permissionRequest(let p): (sessionID, cwd) = (p.sessionID, p.projectDirectory ?? p.cwd)
        case .stop(let p):              (sessionID, cwd) = (p.sessionID, p.projectDirectory ?? p.cwd)
        case .toolStarted(let p):       (sessionID, cwd) = (p.sessionID, p.cwd)
        case .sessionStart, .sessionEnd, .notification, .toolFinished, .subagentStarted, .subagentStopped,
             .stopFailed, .interrupted, .unknown: return nil
        }
        guard let sessionID, let context, let target = JumpTarget(context: context, cwd: cwd) else { return nil }
        return .jumpTargetUpdated(JumpTargetUpdated(
            sessionID: sessionID, jumpTarget: target, timestamp: payload.receivedAt
        ))
    }

    private static func sessionEvents(
        _ payload: ClaudeCodeIncomingEvent,
        context: AgentBridgeEnvelope.HookRuntimeContextDTO?,
        askID: String
    ) -> [AgentEvent] {
        let timestamp = payload.receivedAt

        switch payload.event {
        case .sessionStart(let p):
            guard let sessionID = p.sessionID else { return [] }
            let cwd = p.projectDirectory ?? p.cwd
            let started = SessionStarted(
                sessionID: sessionID,
                title: sessionTitle(cwd: cwd),
                tool: .claudeCode,
                origin: .live,
                // Nothing was asked yet: the first prompt starts the work.
                initialPhase: .idle,
                summary: sessionStartSummary(source: p.source),
                timestamp: timestamp,
                jumpTarget: context.flatMap { JumpTarget(context: $0, cwd: cwd) },
                claudeMetadata: p.sessionTitle.map { ClaudeSessionMetadata(customTitle: $0) },
                keepsTurn: p.source == "compact"
            )
            return [.sessionStarted(started)]

        case .sessionEnd(let p):
            guard let sessionID = p.sessionID else { return [] }
            let reasonSuffix = p.reason.map { " (\($0))" } ?? ""
            let completed = SessionCompleted(
                sessionID: sessionID,
                summary: "Session ended\(reasonSuffix).",
                timestamp: timestamp,
                isSessionEnd: true
            )
            return [.sessionCompleted(completed)]

        case .userPromptSubmit(let p):
            guard let sessionID = p.sessionID else { return [] }
            let trimmed = p.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            let isFromUser = p.isFromUser
            let activity = SessionActivityUpdated(
                sessionID: sessionID,
                summary: isFromUser ? "You: \(short(trimmed, max: 80))" : "Continuing after background work.",
                phase: .running,
                timestamp: timestamp,
                title: titleFromCwd(p.cwd)
            )
            // The reducer keeps the first `initialUserPrompt` it sees, so
            // sending both on every prompt is safe.
            let metadata = SessionMetadataUpdated(
                sessionID: sessionID,
                claudeMetadata: ClaudeSessionMetadata(
                    customTitle: p.sessionTitle,
                    initialUserPrompt: isFromUser ? trimmed : nil,
                    lastUserPrompt: isFromUser ? trimmed : nil
                ),
                timestamp: timestamp
            )
            return [.activityUpdated(activity), .sessionMetadataUpdated(metadata)]

        case .permissionRequest(let p):
            guard let sessionID = p.sessionID else { return [] }
            // AskUserQuestion rides in on a PermissionRequest in Brow's hook
            // shape (see the enum doc comment above) — route it to
            // `questionAsked` instead of `permissionRequested`.
            if p.toolName == "AskUserQuestion",
               let prompt = buildQuestionPrompt(id: askID, toolInput: p.toolInput, toolUseID: p.toolUseID) {
                let asked = QuestionAsked(
                    sessionID: sessionID, prompt: prompt, timestamp: timestamp, agentID: p.agentID
                )
                return [.questionAsked(asked)]
            }
            let requested = PermissionRequested(
                sessionID: sessionID,
                request: buildPermissionRequest(p, id: askID),
                timestamp: timestamp,
                title: titleFromCwd(p.projectDirectory ?? p.cwd),
                agentID: p.agentID
            )
            return [.permissionRequested(requested)]

        case .notification:
            // No AgentEvent equivalent — Brow drops these as a toast-only
            // signal (see `ClaudeCodeStore.recordNotification`); they're
            // almost always a duplicate pre-ping of a PermissionRequest.
            return []

        case .stop(let p):
            guard let sessionID = p.sessionID else { return [] }
            let background = (p.backgroundTasks ?? []).filter { $0.status == "running" }
            let agents = background.filter(\.isAgent)
            let completed = SessionCompleted(
                sessionID: sessionID,
                summary: agents.isEmpty
                    ? "Claude finished responding."
                    : "Waiting for \(agents.count) agent\(agents.count == 1 ? "" : "s")",
                timestamp: timestamp,
                lastAssistantMessage: p.lastAssistantMessage,
                runningAgents: agents.map { .init(id: $0.id, name: $0.name) },
                // A command may be a dev server that never ends, so it does not
                // keep the session from being done.
                runningCommands: background.filter { !$0.isAgent }.map(\.name)
            )
            return [.sessionCompleted(completed)]

        case .stopFailed(let p):
            guard let sessionID = p.sessionID else { return [] }
            let reason = failureText(p.error)
            return [.sessionCompleted(SessionCompleted(
                sessionID: sessionID, summary: reason, timestamp: timestamp,
                lastAssistantMessage: p.lastAssistantMessage ?? p.errorDetails, failure: reason
            ))]

        case .interrupted(let p):
            guard let sessionID = p.sessionID, p.agentID == nil else { return [] }
            return [.sessionCompleted(SessionCompleted(
                sessionID: sessionID, summary: "Interrupted.", timestamp: timestamp, isInterrupt: true
            ))]

        case .toolStarted(let p):
            // The request for these two follows at once and says more.
            guard let sessionID = p.sessionID, !["AskUserQuestion", "ExitPlanMode"].contains(p.toolName) else { return [] }
            return [.workUpdated(WorkUpdated(
                sessionID: sessionID,
                change: .toolStarted(
                    activity: activityDescription(toolName: p.toolName, toolInput: p.toolInput ?? [:]),
                    agentID: p.agentID, agentName: p.agentType
                ),
                timestamp: timestamp,
                title: titleFromCwd(p.cwd)
            ))]

        case .toolFinished(let p):
            // A subagent keeps a list of its own, which would mix with this one.
            guard let sessionID = p.sessionID, p.agentID == nil, let change = taskChange(p) else { return [] }
            return [.workUpdated(WorkUpdated(sessionID: sessionID, change: change, timestamp: timestamp))]

        case .subagentStarted(let p):
            guard let sessionID = p.sessionID, let agentID = p.agentID else { return [] }
            return [.workUpdated(WorkUpdated(
                sessionID: sessionID, change: .agentStarted(id: agentID, name: p.agentType ?? "Agent"), timestamp: timestamp
            ))]

        case .subagentStopped(let p):
            guard let sessionID = p.sessionID, let agentID = p.agentID else { return [] }
            return [.workUpdated(WorkUpdated(
                sessionID: sessionID, change: .agentStopped(id: agentID), timestamp: timestamp
            ))]

        case .unknown:
            return []
        }
    }

    // MARK: - Tasks

    /// Claude keeps its to-do list with ordinary tool calls.
    private static func taskChange(_ p: ToolUsePayload) -> LiveWork.Change? {
        func text(_ value: AnyJSON?) -> String? {
            switch value {
            case .string, .int: value?.asDisplayString
            default: nil
            }
        }
        switch p.toolName {
        case "TaskCreate":
            guard case let .object(response)? = p.toolResponse, case let .object(task)? = response["task"],
                  let id = text(task["id"]), let subject = text(task["subject"]) else { return nil }
            return .taskCreated(id: id, subject: subject)
        case "TaskUpdate":
            guard let id = text(p.toolInput?["taskId"]), let status = text(p.toolInput?["status"]) else { return nil }
            return .taskChanged(id: id, status: .init(rawValue: status))
        case "TodoWrite":
            guard case let .array(todos)? = p.toolInput?["todos"] else { return nil }
            return .tasksReplaced(todos.enumerated().compactMap { index, todo in
                guard case let .object(todo) = todo, let subject = text(todo["content"]) else { return nil }
                return .init(
                    id: "\(index)", subject: subject,
                    status: text(todo["status"]).flatMap(LiveWork.WorkItem.Status.init) ?? .pending
                )
            })
        default:
            return nil
        }
    }

    // MARK: - StopFailure

    private static func failureText(_ error: String?) -> String {
        switch error {
        case "rate_limit": "Usage limit reached"
        case "overloaded", "server_error": "Claude's servers had a problem"
        case "authentication_failed", "oauth_org_not_allowed": "Claude Code is signed out"
        case "billing_error": "Billing problem"
        case "max_output_tokens": "The answer got too long"
        case "model_not_found": "The model isn't available"
        default: "Stopped by an error"
        }
    }

    // MARK: - SessionStart helpers

    static func sessionTitle(cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return SessionState.genericFallbackTitle }
        let base = (cwd as NSString).lastPathComponent
        return base.isEmpty ? SessionState.genericFallbackTitle : base
    }

    /// Project title for the reducer's mid-flight backfill: the derived
    /// project name, or `nil` when `cwd` yields only the generic fallback (so
    /// the backfill has nothing better to adopt and leaves the title alone).
    private static func titleFromCwd(_ cwd: String?) -> String? {
        let derived = sessionTitle(cwd: cwd)
        return derived == SessionState.genericFallbackTitle ? nil : derived
    }

    private static func sessionStartSummary(source: String?) -> String {
        switch source {
        case "resume":  return "Session resumed."
        case "clear":   return "Session cleared."
        case "compact": return "Session compacted."
        default:        return "Session started."
        }
    }

    // MARK: - PermissionRequest

    private static func buildPermissionRequest(_ p: PermissionRequestPayload, id: String) -> PermissionRequest {
        let toolName = p.toolName
        let title = toolName == "ExitPlanMode" ? "Exit plan mode" : "Allow \(toolName)"
        let path = affectedPath(toolInput: p.toolInput, cwd: p.projectDirectory ?? p.cwd)
        return PermissionRequest(
            id: id,
            title: title,
            summary: permissionSummary(toolName: toolName, toolInput: p.toolInput),
            affectedPath: path,
            toolName: toolName,
            toolInput: p.toolInput,
            toolUseID: p.toolUseID,
            suggestions: p.permissionSuggestions ?? []
        )
    }

    private static func permissionSummary(toolName: String, toolInput: [String: AnyJSON]?) -> String {
        if toolName == "ExitPlanMode" {
            return "Claude wants to exit plan mode and start implementation."
        }
        if let activity = specificActivity(toolName: toolName, toolInput: toolInput ?? [:]) {
            return activity
        }
        return "\(AgentTool.claudeCode.displayName) wants to run \(toolName)."
    }

    /// What a tool call is about to do, short enough for a row.
    static func activityDescription(toolName: String, toolInput: [String: AnyJSON]) -> String {
        if toolName == "Bash", let purpose = toolInput["description"]?.asDisplayString, !purpose.isEmpty {
            return short(purpose, max: 64)
        }
        if let activity = specificActivity(toolName: toolName, toolInput: toolInput) { return activity }
        // mcp__<server>__<tool>
        let parts = toolName.components(separatedBy: "__")
        return parts.count >= 3 && parts[0] == "mcp" ? "\(parts[1]): \(parts[2...].joined(separator: " "))" : toolName
    }

    /// Nil for tools without a description of their own.
    private static func specificActivity(toolName: String, toolInput: [String: AnyJSON]) -> String? {
        func basename(_ path: String) -> String {
            let last = (path as NSString).lastPathComponent
            return last.isEmpty ? path : last
        }
        switch toolName {
        case "Bash":
            let cmd = toolInput["command"]?.asDisplayString ?? ""
            return cmd.isEmpty ? "Bash" : short(cmd, max: 64)
        case "Edit":
            return toolInput["file_path"].map { "Editing \(basename($0.asDisplayString))" } ?? "Editing"
        case "Write":
            return toolInput["file_path"].map { "Writing \(basename($0.asDisplayString))" } ?? "Writing"
        case "Read":
            return toolInput["file_path"].map { "Reading \(basename($0.asDisplayString))" } ?? "Reading"
        case "Grep":
            return toolInput["pattern"].map { "Searching \(short($0.asDisplayString, max: 32))" } ?? "Searching"
        case "Glob":
            return toolInput["pattern"].map { "Listing \(short($0.asDisplayString, max: 32))" } ?? "Listing"
        case "WebFetch":
            return toolInput["url"].map { "Fetching \(short($0.asDisplayString, max: 40))" } ?? "Fetching"
        case "WebSearch":
            return toolInput["query"].map { "Searching the web for \(short($0.asDisplayString, max: 36))" } ?? "Searching the web"
        case "TodoWrite", "TaskCreate", "TaskUpdate":
            return "Updating its task list"
        case "Skill":
            return toolInput["skill"].map { "Using the \($0.asDisplayString) skill" } ?? "Using a skill"
        case "Task", "Agent":
            return toolInput["description"].map { "Subagent: \(short($0.asDisplayString, max: 40))" } ?? "Running subagent"
        default:
            return nil
        }
    }

    private static func affectedPath(toolInput: [String: AnyJSON]?, cwd: String?) -> String {
        guard let toolInput else { return cwd ?? "" }
        for key in ["file_path", "path", "notebook_path", "target_file", "working_directory"] {
            if let value = toolInput[key]?.asDisplayString, !value.isEmpty { return value }
        }
        if let command = toolInput["command"]?.asDisplayString, !command.isEmpty { return command }
        return cwd ?? ""
    }

    private static func short(_ s: String, max: Int) -> String {
        guard s.count > max else { return s }
        return String(s.prefix(max - 1)) + "…"
    }

    // MARK: - AskUserQuestion → QuestionPrompt

    /// Ported from Open Island's `questionPrompt` (ClaudeHooks.swift:822-878),
    /// widened to also accept the simpler `{ question: "..." }` shape.
    /// Appends a synthetic freeform "Other" option per question, matching
    /// the reference (ClaudeHooks.swift:854-857) and Claude Code's own CLI
    /// behavior (the model is told not to add one; the client does).
    private static func buildQuestionPrompt(
        id: String,
        toolInput: [String: AnyJSON]?,
        toolUseID: String?
    ) -> QuestionPrompt? {
        guard let toolInput else { return nil }

        // Simple shape: top-level "question" string, no options.
        if case let .string(text)? = toolInput["question"], !text.isEmpty {
            let item = QuestionPromptItem(
                question: text,
                header: text,
                options: [QuestionOption(label: "Other", description: "", allowsFreeform: true)]
            )
            return QuestionPrompt(id: id, title: text, questions: [item], toolUseID: toolUseID)
        }

        // Structured shape: questions: [{ question, header, options, multiSelect }]
        guard case let .array(rawQuestions)? = toolInput["questions"] else { return nil }

        let items: [QuestionPromptItem] = rawQuestions.compactMap { raw in
            guard case let .object(q) = raw,
                  case let .string(questionText)? = q["question"], !questionText.isEmpty
            else { return nil }

            let header: String
            if case let .string(h)? = q["header"] { header = h } else { header = questionText }

            var options: [QuestionOption] = []
            if case let .array(rawOptions)? = q["options"] {
                for rawOption in rawOptions {
                    guard case let .object(o) = rawOption,
                          case let .string(label)? = o["label"], !label.isEmpty
                    else { continue }
                    var description = ""
                    if case let .string(d)? = o["description"] { description = d }
                    options.append(QuestionOption(label: label, description: description))
                }
            }
            guard !options.isEmpty else { return nil }
            options.append(QuestionOption(label: "Other", description: "", allowsFreeform: true))

            var multiSelect = false
            if case let .bool(m)? = q["multiSelect"] { multiSelect = m }

            return QuestionPromptItem(question: questionText, header: header, options: options, multiSelect: multiSelect)
        }

        guard !items.isEmpty else { return nil }
        let title = items.count == 1 ? items[0].question : "Claude has \(items.count) questions for you."
        return QuestionPrompt(id: id, title: title, questions: items, toolUseID: toolUseID)
    }
}
