import XCTest
@testable import Brow

/// TDD test for Task 2.5's pure ranking/grouping/staleness logic that
/// drives the v8 session list: `AIAppModel.displayPriority`,
/// `surfacedSessions(now:)`, `islandSessionSections(group:sort:now:)`, and
/// `AgentSession.isStaleCompleted(now:threshold:)`. Every case supplies its
/// own `now`/`threshold` — no wall-clock reads, so results are
/// deterministic.
@MainActor
final class SessionListDerivationTests: XCTestCase {
    private func ts(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    // MARK: - displayPriority

    func testDisplayPriorityOrdersAttentionAboveRunningAboveCompleted() {
        let m = AIAppModel()
        let now = ts(10_000)

        var attention = AgentSession(id: "a", tool: .claudeCode)
        attention.phase = .waitingForApproval
        attention.updatedAt = now

        var running = AgentSession(id: "r", tool: .claudeCode)
        running.phase = .running
        running.updatedAt = now

        var completed = AgentSession(id: "c", tool: .claudeCode)
        completed.phase = .completed
        completed.updatedAt = now

        let attentionScore = m.displayPriority(for: attention, now: now)
        let runningScore = m.displayPriority(for: running, now: now)
        let completedScore = m.displayPriority(for: completed, now: now)

        XCTAssertGreaterThan(attentionScore, runningScore)
        XCTAssertGreaterThan(runningScore, completedScore)
    }

    // MARK: - surfacedSessions(now:)

    func testSurfacedSessionsExcludesNonVisible() {
        let m = AIAppModel()
        let now = ts(10_000)

        var visible = AgentSession(id: "visible", tool: .claudeCode)
        visible.phase = .running
        visible.isProcessAlive = true
        visible.updatedAt = now

        var hidden = AgentSession(id: "hidden", tool: .claudeCode)
        hidden.phase = .running
        hidden.isProcessAlive = false
        hidden.isHookManaged = false
        hidden.updatedAt = now

        m.state.sessionsByID = ["visible": visible, "hidden": hidden]

        let surfaced = m.surfacedSessions(now: now)

        XCTAssertEqual(surfaced.map(\.id), ["visible"])
    }

    // MARK: - islandSessionSections(group: .state)

    func testGroupByStateBucketsCorrectly() {
        let m = AIAppModel()
        let now = ts(10_000)

        var approval = AgentSession(id: "approval", tool: .claudeCode)
        approval.phase = .waitingForApproval
        approval.updatedAt = now

        var running = AgentSession(id: "running", tool: .claudeCode)
        running.phase = .running
        running.isProcessAlive = true
        running.updatedAt = now

        // Completed sessions are only visible in the island while their
        // hook connection is still attached (isSessionEnded == false) —
        // matches AgentSession.isVisibleInIsland's real-world rule for a
        // "just finished a turn, hasn't received SessionEnd yet" session.
        var justDone = AgentSession(id: "justDone", tool: .claudeCode)
        justDone.phase = .completed
        justDone.isHookManaged = true
        justDone.isSessionEnded = false
        justDone.updatedAt = now

        var staleIdle = AgentSession(id: "staleIdle", tool: .claudeCode)
        staleIdle.phase = .completed
        staleIdle.isHookManaged = true
        staleIdle.isSessionEnded = false
        staleIdle.updatedAt = now.addingTimeInterval(-3_600)

        m.state.sessionsByID = [
            "approval": approval,
            "running": running,
            "justDone": justDone,
            "staleIdle": staleIdle,
        ]

        let sections = m.islandSessionSections(group: .state, sort: .attention, now: now)
        let sectionsByID = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0) })

        XCTAssertEqual(sectionsByID["state-approval"]?.sessions.map(\.id), ["approval"])
        XCTAssertEqual(sectionsByID["state-running"]?.sessions.map(\.id), ["running"])
        XCTAssertEqual(sectionsByID["state-done"]?.sessions.map(\.id), ["justDone"])
        XCTAssertEqual(sectionsByID["state-idle"]?.sessions.map(\.id), ["staleIdle"])
        XCTAssertNil(sectionsByID["state-answer"])
    }

    // MARK: - islandSessionSections(sort: .lastUpdate)

    func testSortByLastUpdateOrdersByUpdatedAt() {
        let m = AIAppModel()
        let now = ts(10_000)

        var older = AgentSession(id: "older", tool: .claudeCode)
        older.phase = .completed
        older.isHookManaged = true
        older.isSessionEnded = false
        older.updatedAt = now.addingTimeInterval(-600)

        var newer = AgentSession(id: "newer", tool: .claudeCode)
        newer.phase = .completed
        newer.isHookManaged = true
        newer.isSessionEnded = false
        newer.updatedAt = now.addingTimeInterval(-10)

        m.state.sessionsByID = ["older": older, "newer": newer]

        let sections = m.islandSessionSections(group: .none, sort: .lastUpdate, now: now)

        XCTAssertEqual(sections.first?.sessions.map(\.id), ["newer", "older"])
    }

    // MARK: - AgentSession.isStaleCompleted(now:threshold:)

    func testIsStaleCompletedThreshold() {
        var session = AgentSession(id: "s", tool: .claudeCode)
        session.phase = .completed
        session.updatedAt = ts(10_000)

        XCTAssertTrue(session.isStaleCompleted(now: ts(10_000 + 300), threshold: 300))
        XCTAssertFalse(session.isStaleCompleted(now: ts(10_000 + 299), threshold: 300))
    }

    // MARK: - Row text

    private func session(opening: String?, latest: String?, phase: SessionPhase, summary: String) -> AgentSession {
        AgentSession(
            id: "s", title: "shop", tool: .claudeCode, phase: phase, summary: summary,
            claudeMetadata: ClaudeSessionMetadata(initialUserPrompt: opening, lastUserPrompt: latest)
        )
    }

    func testIdleSessionIsListedAsIdleWithoutACompletionCard() {
        let m = AIAppModel()
        let now = ts(10_000)
        m.state.sessionsByID["s"] = AgentSession(id: "s", tool: .claudeCode, phase: .idle, updatedAt: now, isProcessAlive: true)

        XCTAssertEqual(m.islandSessionSections(group: .state, sort: .attention, now: now).map(\.title), ["Idle"])
        XCTAssertNil(m.completionCardSession(now: now))
    }

    func testRowWithoutAPromptShowsTheProject() {
        let row = session(opening: nil, latest: nil, phase: .running, summary: "Session started.")
        XCTAssertEqual(row.rowTitle, "shop")
        XCTAssertNil(row.rowProject, "the project is already the title")
        XCTAssertEqual(row.rowDetail, "Session started.")
    }

    func testRowTitleIsTheOpeningPromptOnOneLine() {
        let running = session(opening: "Fix\n  rounding", latest: "Fix\n  rounding", phase: .running, summary: "You: Fix")
        XCTAssertEqual(running.rowTitle, "Fix rounding")
        XCTAssertEqual(running.rowProject, "shop")
        XCTAssertEqual(running.rowDetail, "", "the only prompt is already the title")

        let done = session(opening: "Fix rounding", latest: "Fix rounding", phase: .completed, summary: "All green.")
        XCTAssertEqual(done.rowDetail, "All green.")
    }

    func testRowDetailShowsTheLatestPromptUnlessAttentionIsNeeded() {
        let later = session(opening: "Fix rounding", latest: "Add tests", phase: .running, summary: "You: Add tests")
        XCTAssertEqual(later.rowDetail, "You: Add tests")

        let asking = AgentSession(
            id: "s", tool: .claudeCode, phase: .waitingForApproval, summary: "Run a command",
            permissionRequest: PermissionRequest(
                id: "p", title: "", summary: "", affectedPath: "", toolName: "Bash", toolInput: ["command": .string("npm test")]
            )
        )
        XCTAssertEqual(asking.rowDetail, "wants to run npm test")
    }

    func testAttachmentMarkersAreNotPartOfAPrompt() {
        let row = session(opening: "[Image #1] make it readable [Image: source: /tmp/a b.png]", latest: "[Image #3]", phase: .running, summary: "You: x")
        XCTAssertEqual(row.rowTitle, "make it readable")
        XCTAssertEqual(row.rowDetail, "You: sent an image")
    }

    func testAgeIsShort() {
        let row = AgentSession(id: "s", tool: .claudeCode, phase: .completed, updatedAt: ts(0))
        let ages = [-5, 0, 59, 60, 584, 3_599, 3_600, 86_399, 86_400, 200_000].map { row.rowAge(now: ts($0)) }
        XCTAssertEqual(ages, ["now", "now", "now", "1m", "9m", "59m", "1h", "23h", "1d", "2d"])
    }

    /// A working session reports all the time, so its last report says nothing.
    func testARunningSessionShowsHowLongItsTurnTakes() {
        var row = AgentSession(id: "s", tool: .claudeCode, phase: .running, updatedAt: ts(290))
        row.work.turnStartedAt = ts(0)
        XCTAssertEqual(row.rowAge(now: ts(30)), "<1m")
        XCTAssertEqual(row.rowAge(now: ts(300)), "5m")
    }
}
