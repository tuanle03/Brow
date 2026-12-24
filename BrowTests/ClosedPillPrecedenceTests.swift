import XCTest
@testable import Brow

/// The closed pill's resolver (`AIAppModel.closedPillContent`): a session that
/// needs the user takes the whole pill, music and running sessions share it,
/// the mascot only fills an otherwise empty one.
@MainActor
final class ClosedPillPrecedenceTests: XCTestCase {
    private func ts(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func upsert(_ model: AIAppModel, _ session: AgentSession) {
        model.state.sessionsByID[session.id] = session
    }

    func testAttentionBeatsMusic() {
        let m = AIAppModel()
        upsert(m, AgentSession(id: "s1", tool: .claudeCode, phase: .waitingForApproval, updatedAt: ts(1)))

        XCTAssertEqual(
            m.closedPillContent(musicPlaying: true, mascotEnabled: true),
            .attention(sessionID: "s1")
        )
    }

    func testRunningSessionsAndMusicShareThePill() {
        let m = AIAppModel()
        upsert(m, AgentSession(id: "s1", tool: .claudeCode, phase: .running, updatedAt: ts(1), isProcessAlive: true))
        upsert(m, AgentSession(id: "s2", tool: .claudeCode, phase: .running, updatedAt: ts(2), isProcessAlive: true))
        upsert(m, AgentSession(id: "s3", tool: .claudeCode, phase: .idle, updatedAt: ts(3), isProcessAlive: true))

        XCTAssertEqual(m.closedPillContent(musicPlaying: true, mascotEnabled: true), .lanes(music: true, running: 2))
        XCTAssertEqual(m.closedPillContent(musicPlaying: false, mascotEnabled: true), .lanes(music: false, running: 2))
        XCTAssertEqual(m.runningSessions.map(\.id), ["s2", "s1"])
    }

    func testIdleSessionLeavesThePillAlone() {
        let m = AIAppModel()
        upsert(m, AgentSession(id: "s1", tool: .claudeCode, phase: .idle, updatedAt: ts(1), isProcessAlive: true))

        XCTAssertEqual(m.closedPillContent(musicPlaying: false, mascotEnabled: false), .empty)
    }

    // MARK: - Request text

    private func request(_ tool: String?, _ input: [String: AnyJSON] = [:]) -> String {
        AgentSession(
            id: "s", tool: .claudeCode, phase: .waitingForApproval,
            permissionRequest: PermissionRequest(id: "p", title: "", summary: "", affectedPath: "", toolName: tool, toolInput: input)
        ).attentionText
    }

    func testAttentionTextNamesTheAction() {
        XCTAssertEqual(request("Bash", ["command": .string("git push")]), "wants to run git push")
        XCTAssertEqual(request("Edit", ["file_path": .string("/a/b/auth.rb")]), "wants to edit auth.rb")
        XCTAssertEqual(request("Write", ["file_path": .string("/a/b/new.md")]), "wants to write new.md")
        XCTAssertEqual(request("ExitPlanMode"), "has a plan to review")
        XCTAssertEqual(request("mcp__db__query"), "wants to use mcp__db__query")
        XCTAssertEqual(request("Bash"), "wants to run a command")
        XCTAssertEqual(request(nil), "needs approval")
    }

    func testAttentionTextIsOneLine() {
        let text = request("Bash", ["command": .string("cat <<EOF\n  hello\nEOF\n" + String(repeating: "x", count: 5_000))])
        XCTAssertTrue(text.hasPrefix("wants to run cat <<EOF hello EOF x"))
        XCTAssertFalse(text.contains("\n"))
        XCTAssertLessThan(text.count, 250)
    }

    func testAttentionTextForAQuestion() {
        let session = AgentSession(
            id: "s", tool: .claudeCode, phase: .waitingForAnswer,
            questionPrompt: QuestionPrompt(title: "Which database?", questions: [])
        )
        XCTAssertEqual(session.attentionText, "asks: Which database?")
    }

    func testMusicBeatsMascot() {
        let m = AIAppModel()

        XCTAssertEqual(m.closedPillContent(musicPlaying: true, mascotEnabled: true), .lanes(music: true, running: 0))
    }

    func testMascotWhenOnlyMascotEnabled() {
        let m = AIAppModel()

        XCTAssertEqual(m.closedPillContent(musicPlaying: false, mascotEnabled: true), .mascot)
    }

    func testEmptyWhenNothing() {
        let m = AIAppModel()

        XCTAssertEqual(m.closedPillContent(musicPlaying: false, mascotEnabled: false), .empty)
    }

    /// Default `isProcessAlive: false`, not hook-managed, not demo — so
    /// `AgentSession.isVisibleInIsland` is false despite `phase == .running`,
    /// and the resolver must not count it as running.
    func testNonVisibleRunningSessionDoesNotTriggerRunning() {
        let m = AIAppModel()
        upsert(m, AgentSession(id: "s1", tool: .claudeCode, phase: .running, updatedAt: ts(1)))

        XCTAssertEqual(m.closedPillContent(musicPlaying: false, mascotEnabled: false), .empty)
    }

    /// What is on screen must not change under the pointer, so a newer request
    /// waits its turn.
    func testTheRequestThatWaitsLongestComesFirst() {
        let m = AIAppModel()
        upsert(m, AgentSession(id: "old", tool: .claudeCode, phase: .waitingForApproval, updatedAt: ts(1)))
        upsert(m, AgentSession(id: "new", tool: .codex, phase: .waitingForAnswer, updatedAt: ts(2)))

        XCTAssertEqual(
            m.closedPillContent(musicPlaying: false, mascotEnabled: false),
            .attention(sessionID: "old")
        )
        XCTAssertEqual(m.waitingSessions.map(\.id), ["old", "new"])
        XCTAssertEqual(m.waitingCount, 2)
    }

    // MARK: - Just finished

    func testAFinishedTurnShowsBrieflyAheadOfMusicButBehindARequest() {
        let m = AIAppModel()
        upsert(m, AgentSession(id: "s1", tool: .claudeCode, phase: .completed, updatedAt: ts(1), isProcessAlive: true))
        let peek = FinishedPeek(sessionID: "s1", title: "shop", detail: "is done")
        XCTAssertEqual(m.closedPillContent(musicPlaying: true, mascotEnabled: true, finished: peek), .finished(peek))

        upsert(m, AgentSession(id: "s2", tool: .claudeCode, phase: .waitingForApproval, updatedAt: ts(2)))
        XCTAssertEqual(
            m.closedPillContent(musicPlaying: true, mascotEnabled: true, finished: peek), .attention(sessionID: "s2")
        )
    }

    func testASessionAtWorkAgainIsNotFinished() {
        let m = AIAppModel()
        upsert(m, AgentSession(id: "s1", tool: .claudeCode, phase: .running, updatedAt: ts(1), isProcessAlive: true))
        let peek = FinishedPeek(sessionID: "s1", title: "shop", detail: "is done")
        XCTAssertEqual(
            m.closedPillContent(musicPlaying: false, mascotEnabled: true, finished: peek), .lanes(music: false, running: 1)
        )
    }

    // MARK: - Activities

    func testActivitiesCountAsRunning() {
        let m = AIAppModel()
        _ = m.apply(ActivityUpdate(id: "deploy", title: "Deploy", progress: 0.4), now: ts(1))
        XCTAssertEqual(m.closedPillContent(musicPlaying: false, mascotEnabled: true), .lanes(music: false, running: 1))
        XCTAssertEqual(m.onlyRunning?.title, "Deploy")
        XCTAssertEqual(m.onlyRunning?.progress, "40%")

        upsert(m, AgentSession(id: "s1", tool: .claudeCode, phase: .running, updatedAt: ts(1), isProcessAlive: true))
        XCTAssertEqual(m.closedPillContent(musicPlaying: false, mascotEnabled: true), .lanes(music: false, running: 2))
        XCTAssertNil(m.onlyRunning)
    }
}
