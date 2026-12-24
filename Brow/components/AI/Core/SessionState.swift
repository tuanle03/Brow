import Foundation

/// The single source of truth for all `AgentSession` mutations. A pure
/// reducer, ported from Open Island's `SessionState.apply` and trimmed to
/// Brow's `AgentEvent`.
///
/// PURITY (hard constraint): no `Date()`/`Date.now`, no randomness, no I/O,
/// no singletons. Every mutation driven by `apply(_:)` reads its timestamp
/// off the incoming event. This purity is what makes the whole session
/// lifecycle unit-testable without wall-clock flakiness — see
/// `BrowTests/SessionStateTests.swift`.
struct SessionState: Equatable, Sendable {
    var sessionsByID: [String: AgentSession]

    /// Title a session gets before any `cwd`-bearing event names its project
    /// — a mid-flight upserted session (missed `SessionStart`) starts here.
    /// The row shows this verbatim until a later event backfills the real
    /// project name (see `backfilledTitle`).
    static let genericFallbackTitle = "Claude Code"

    init(sessionsByID: [String: AgentSession] = [:]) {
        self.sessionsByID = sessionsByID
    }

    /// Title backfill rule (pure, testable). A session that missed its
    /// `SessionStart` carries the generic fallback title; when a later event
    /// derives a real project name from its `cwd`, adopt it — but never let a
    /// generic/empty incoming title clobber a real one already set.
    static func backfilledTitle(current: String, incoming: String?) -> String {
        guard let incoming, !incoming.isEmpty, incoming != genericFallbackTitle else { return current }
        return (current.isEmpty || current == genericFallbackTitle) ? incoming : current
    }

    // MARK: - apply

    /// Monotonic-`updatedAt` guard added on top of the reference: an event
    /// older than the session's current `updatedAt` is a stale/out-of-order
    /// delivery and must not resurrect or mutate the session (see
    /// `testCompletionAndMonotonicUpdatedAt`). `sessionStarted` is exempt —
    /// it's a fresh-start signal, not an incremental update, so it always
    /// applies. `markProcessLiveness` is also exempt (not part of `apply`);
    /// liveness polling has its own cadence, independent of event ordering.
    ///
    /// Upsert-on-any-event: unlike the reference (which relies on an
    /// `AppModel`-level JSONL/registry reconciliation pass Brow hasn't
    /// ported yet), every non-`sessionStarted` case below creates a session
    /// on first sighting instead of dropping the event when the id is
    /// unknown. Without this, a session Brow attaches to mid-flight (its
    /// `SessionStart` fired before the bridge was listening) never
    /// materializes — every later event is silently dropped and the v8
    /// list stays empty even though hook events are arriving. This mirrors
    /// the old `ClaudeCodeStore`'s `touchSession`/`recordUserPrompt`, which
    /// already created a session record from any event, not just
    /// `SessionStart`. `actionableStateResolved` is deliberately excluded —
    /// it only makes sense against a session already in an actionable
    /// phase, so it can't conjure one into existence. `sessionCompleted` is
    /// also excluded: `ClaudeEventMapping` maps Claude's `.stop` hook
    /// (end-of-turn, no `isSessionEnd`) to this case too, so upserting here
    /// would let a missed-SessionStart session's first-ever event be a
    /// `Stop` that immediately synthesizes-then-completes it — a spurious
    /// "done" card for a session never seen running.
    mutating func apply(_ event: AgentEvent) {
        switch event {
        case let .sessionStarted(payload):
            let previous = sessionsByID[payload.sessionID]
            let turnGoesOn = payload.keepsTurn == true
                && (previous?.phase == .running || previous?.phase.requiresAttention == true)
            var session = AgentSession(
                id: payload.sessionID,
                title: payload.title,
                tool: payload.tool,
                origin: payload.origin,
                attachmentState: .attached,
                phase: turnGoesOn ? .running : payload.initialPhase,
                summary: payload.summary,
                updatedAt: payload.timestamp,
                firstSeenAt: previous?.firstSeenAt,
                // `SessionStart` also fires on compact and resume, with the same
                // id: it is the same conversation, so keep what is known.
                jumpTarget: payload.jumpTarget ?? previous?.jumpTarget,
                claudeMetadata: payload.claudeMetadata?.merged(onto: previous?.claudeMetadata) ?? previous?.claudeMetadata,
                codexMetadata: payload.codexMetadata ?? previous?.codexMetadata,
                isRemote: payload.isRemote,
                isHookManaged: payload.origin == .live
            )
            session.isSessionEnded = false
            session.isProcessAlive = true
            session.processNotSeenCount = 0
            if let previous {
                // Their hooks still wait; the store tells when they do not.
                session.asks = previous.asks
                if payload.keepsTurn == true {
                    session.work = previous.work
                    session.failure = previous.failure
                }
                session.settle(otherwise: session.phase)
            }
            upsert(session)

        case let .activityUpdated(payload):
            guard var session = upsertedSession(id: payload.sessionID, timestamp: payload.timestamp) else {
                return
            }

            // A turn goes on when the agents it waited for report back; a prompt
            // to a session at rest starts a new one, as does the first one Brow sees.
            if payload.phase == .running,
               session.phase == .idle || session.phase == .completed || session.work.turnStartedAt == nil {
                if payload.isFromUser != false || !session.work.waitedForAgents || session.work.turnStartedAt == nil {
                    session.work.turnStartedAt = payload.timestamp
                }
                session.work.commands = []
                session.failure = nil
            }
            if payload.phase == .running {
                session.work.turnEnded = false
                session.work.waitedForAgents = false
            }
            // Progress says nothing about a request that is still open.
            if payload.phase != .running { session.asks = [] }
            if session.asks.isEmpty {
                session.phase = payload.phase
                session.summary = payload.summary
            }

            session.title = SessionState.backfilledTitle(current: session.title, incoming: payload.title)
            session.updatedAt = payload.timestamp
            upsert(session)

        case let .permissionRequested(payload):
            guard var session = upsertedSession(id: payload.sessionID, timestamp: payload.timestamp) else {
                return
            }

            session.enqueue(PendingAsk(
                content: .permission(payload.request), askedAt: payload.timestamp, agentID: payload.agentID
            ))
            session.title = SessionState.backfilledTitle(current: session.title, incoming: payload.title)
            session.updatedAt = payload.timestamp
            upsert(session)

        case let .questionAsked(payload):
            guard var session = upsertedSession(id: payload.sessionID, timestamp: payload.timestamp) else {
                return
            }

            session.enqueue(PendingAsk(
                content: .question(payload.prompt), askedAt: payload.timestamp, agentID: payload.agentID
            ))
            session.updatedAt = payload.timestamp
            upsert(session)

        case let .sessionCompleted(payload):
            // Guard-on-existence only (no upsert): `ClaudeEventMapping` maps
            // Claude's `.stop` hook (end-of-TURN, fires every turn boundary,
            // no `isSessionEnd`) to this case too. If a `Stop` were the
            // first event seen for a missed-SessionStart id, upserting would
            // synthesize a session the case body immediately marks
            // `.completed` — a spurious "done" card for a session the user
            // never saw start or run. A completion for an unknown session
            // has nothing sensible to attach to, so drop it.
            guard var session = sessionsByID[payload.sessionID], payload.timestamp >= session.updatedAt else {
                return
            }

            let agents = payload.runningAgents ?? []
            session.summary = payload.summary
            session.failure = payload.failure
            session.work.activity = nil
            session.work.turnEnded = true
            session.work.waitedForAgents = !agents.isEmpty
            session.work.lastTurn = session.work.turnStartedAt.map { payload.timestamp.timeIntervalSince($0) }
            // The hook lists what is really left; what was counted before may
            // include agents that were stopped without a word. Keep what is
            // known about the ones that go on.
            session.work.agents = agents.map { agent in
                session.work.agents.first { $0.id == agent.id } ?? agent
            }
            session.work.commands = payload.runningCommands ?? []
            session.updatedAt = payload.timestamp

            if payload.isSessionEnd == true {
                session.isSessionEnded = true
                session.asks = []
                session.phase = .completed
            } else {
                // Requests from subagents outlive the turn that started them.
                session.asks.removeAll { $0.agentID == nil }
                if payload.isInterrupt == true {
                    session.settle(otherwise: .idle)
                } else {
                    session.settle(otherwise: agents.isEmpty || payload.failure != nil ? .completed : .running)
                }
            }
            if let message = payload.lastAssistantMessage {
                session.claudeMetadata = ClaudeSessionMetadata(lastAssistantMessage: message).merged(onto: session.claudeMetadata)
            }
            upsert(session)

        case let .jumpTargetUpdated(payload):
            // Existing sessions only. The mapper sends this alongside `Stop`
            // too, and creating a session here would bring back the spurious
            // "done" card that `sessionCompleted` guards against. Knowing where
            // a session lives is not activity, so `updatedAt` stays as it is.
            guard var session = sessionsByID[payload.sessionID], payload.timestamp >= session.updatedAt else {
                return
            }

            session.jumpTarget = payload.jumpTarget
            upsert(session)

        case let .sessionMetadataUpdated(payload):
            guard var session = upsertedSession(id: payload.sessionID, timestamp: payload.timestamp) else {
                return
            }

            // Each field is independently optional — a Claude-only update
            // leaves `codexMetadata` nil meaning "untouched", not "clear it".
            if let claudeMetadata = payload.claudeMetadata {
                session.claudeMetadata = claudeMetadata.merged(onto: session.claudeMetadata)
            }
            if let codexMetadata = payload.codexMetadata { session.codexMetadata = codexMetadata }
            session.updatedAt = payload.timestamp
            upsert(session)

        case let .actionableStateResolved(payload):
            guard var session = sessionsByID[payload.sessionID], payload.timestamp >= session.updatedAt else {
                return
            }

            guard session.phase.requiresAttention else { return }

            session.asks.removeAll { payload.askID == nil || $0.id == payload.askID }
            // The turn, and the last agent too, may have ended in the meantime.
            session.settle(otherwise: session.work.turnEnded && session.work.agents.isEmpty ? .completed : .running)
            if session.asks.isEmpty { session.summary = payload.summary }
            session.updatedAt = payload.timestamp
            upsert(session)

        case let .workUpdated(payload):
            // Claude Code runs agents of its own after a turn. The end of one says
            // nothing about a session that is unknown or at rest.
            if case .agentStopped = payload.change {
                guard let known = sessionsByID[payload.sessionID] else { return }
                guard known.phase == .running || known.phase.requiresAttention else {
                    sessionsByID[payload.sessionID]?.work.apply(payload.change)
                    return
                }
            }
            guard var session = upsertedSession(id: payload.sessionID, timestamp: payload.timestamp) else {
                return
            }

            // These reports come from hooks that run beside the agent, so one can
            // arrive after the turn it belongs to has ended. It must not start
            // the session up again.
            if case .toolStarted = payload.change, !(session.phase == .running || session.phase.requiresAttention) {
                return
            }
            session.work.apply(payload.change)
            if case .agentStopped = payload.change, session.phase == .running, session.work.turnEnded,
               session.work.agents.isEmpty {
                session.phase = .completed
            }
            session.title = SessionState.backfilledTitle(current: session.title, incoming: payload.title)
            session.updatedAt = payload.timestamp
            upsert(session)
        }
    }

    /// Returns the existing session for `id` (subject to the monotonic
    /// `updatedAt` guard), or synthesizes a bare hook-managed one if this is
    /// the first event seen for `id`. `nil` means "drop the event" — either
    /// it's stale (older than the session's `updatedAt`) or the caller
    /// should not create a session (not used by `actionableStateResolved`,
    /// see its own guard). Synthesized sessions default to Claude Code —
    /// the only tool wired through `ClaudeEventMapping` today — and
    /// `isHookManaged = true`, matching every session this reducer sees in
    /// Brow's current Core scope.
    private func upsertedSession(id: String, timestamp: Date) -> AgentSession? {
        if let existing = sessionsByID[id] {
            return timestamp >= existing.updatedAt ? existing : nil
        }
        return AgentSession(
            id: id,
            title: SessionState.genericFallbackTitle,
            tool: .claudeCode,
            attachmentState: .attached,
            updatedAt: timestamp,
            isHookManaged: true,
            isProcessAlive: true
        )
    }

    // MARK: - Reconciliation / liveness

    @discardableResult
    mutating func reconcileAttachmentStates(_ updates: [String: SessionAttachmentState]) -> Bool {
        var changed = false

        for (sessionID, attachmentState) in updates {
            guard var session = sessionsByID[sessionID], session.attachmentState != attachmentState else {
                continue
            }

            session.attachmentState = attachmentState
            upsert(session)
            changed = true
        }

        return changed
    }

    /// Update process liveness for all tracked sessions based on process
    /// discovery. Hook-managed sessions get 2-consecutive-miss eviction:
    /// `processNotSeenCount` increments each miss and, at 2, the session is
    /// force-ended (`isSessionEnded = true, phase = .completed`) so it can't
    /// get stuck visible forever if its `SessionEnd` hook never arrives.
    mutating func markProcessLiveness(aliveIDs: Set<String>) {
        for (id, var session) in sessionsByID {
            // Remote sessions have no local process — stay alive as long as
            // the bridge is delivering hook events.
            if session.isRemote {
                continue
            }

            if session.isHookManaged {
                if session.isSessionEnded {
                    continue
                }

                if aliveIDs.contains(id) {
                    session.processNotSeenCount = 0
                } else {
                    session.processNotSeenCount += 1
                    if session.processNotSeenCount >= 2 {
                        session.isSessionEnded = true
                        session.phase = .completed
                    }
                }

                upsert(session)
                continue
            }

            if aliveIDs.contains(id) {
                session.isProcessAlive = true
                session.processNotSeenCount = 0
            } else {
                session.processNotSeenCount += 1
                session.isProcessAlive = session.processNotSeenCount < 2
            }

            upsert(session)
        }
    }

    /// Remove sessions that are no longer visible in the island. Returns
    /// `true` if any sessions were removed.
    @discardableResult
    mutating func removeInvisibleSessions() -> Bool {
        let before = sessionsByID.count
        sessionsByID = sessionsByID.filter { _, session in session.isVisibleInIsland }
        return sessionsByID.count != before
    }

    private mutating func upsert(_ session: AgentSession) {
        sessionsByID[session.id] = session
    }
}

private extension AgentSession {
    /// Puts a request at the end of the line. The one on screen stays there, so
    /// it cannot change under the pointer.
    mutating func enqueue(_ ask: PendingAsk) {
        asks.removeAll { $0.id == ask.id }
        asks.append(ask)
        settle(otherwise: phase)
    }

    /// The phase follows from the requests, and only without any from `rest`.
    mutating func settle(otherwise rest: SessionPhase) {
        guard let ask = asks.first else {
            phase = rest
            return
        }
        phase = ask.phase
        switch ask.content {
        case let .permission(request): summary = request.summary
        case let .question(prompt): summary = prompt.title
        }
    }
}
