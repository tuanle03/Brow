import XCTest
@testable import Brow

/// Hook payloads as Claude Code 2.1.354 sends them, driven through decoding,
/// mapping and the reducer.
@MainActor
final class LiveWorkTests: XCTestCase {
    private let model = AIAppModel()
    private var clock: TimeInterval = 0

    private var session: AgentSession { model.state.sessionsByID["s1"]! }

    private func send(_ name: String, _ fields: [String: Any] = [:], askID: String = UUID().uuidString) throws {
        clock += 1
        var object = fields
        object["hook_event_name"] = name
        object["session_id"] = "s1"
        object["cwd"] = "/work/shop"
        let data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try XCTUnwrap(ClaudeCodeIncomingEvent.decode(from: data))
        let event = ClaudeCodeIncomingEvent(
            receivedAt: Date(timeIntervalSince1970: clock), hookName: decoded.hookName, event: decoded.event,
            rawJSON: decoded.rawJSON
        )
        model.ingest(ClaudeEventMapping.mapClaudeEvent(event, context: nil, askID: askID))
    }

    private func bash(_ command: String, _ description: String? = nil) -> [String: Any] {
        var input: [String: Any] = ["command": command]
        input["description"] = description
        return ["tool_name": "Bash", "tool_input": input]
    }

    // MARK: - Progress

    func testARunningSessionSaysWhatItDoes() throws {
        try send("UserPromptSubmit", ["prompt": "Fix the cart"])
        try send("PreToolUse", bash("npm test -- --run", "Run the tests"))
        XCTAssertEqual(session.phase, .running)
        XCTAssertEqual(session.rowDetail, "Run the tests")
    }

    func testTaskListGivesProgress() throws {
        try send("UserPromptSubmit", ["prompt": "Fix the cart"])
        for (id, subject) in [("1", "Find the bug"), ("2", "Write a test")] {
            try send("PostToolUse", [
                "tool_name": "TaskCreate", "tool_input": ["subject": subject],
                "tool_response": ["task": ["id": id, "subject": subject]],
            ])
        }
        try send("PostToolUse", ["tool_name": "TaskUpdate", "tool_input": ["taskId": "1", "status": "completed"]])
        try send("PostToolUse", ["tool_name": "TaskUpdate", "tool_input": ["taskId": "2", "status": "in_progress"]])
        XCTAssertEqual(session.progressCount, "1/2")
        XCTAssertEqual(session.rowDetail, "1/2 Write a test")

        try send("PostToolUse", ["tool_name": "TaskUpdate", "tool_input": ["taskId": "2", "status": "completed"]])
        XCTAssertNil(session.progressCount, "nothing is left to count")
    }

    func testASubagentsTaskListStaysOutOfTheSessions() throws {
        try send("UserPromptSubmit", ["prompt": "x"])
        try send("PostToolUse", [
            "tool_name": "TaskCreate", "tool_input": ["subject": "Inner"], "agent_id": "a1",
            "tool_response": ["task": ["id": "9", "subject": "Inner"]],
        ])
        XCTAssertTrue(session.work.tasks.isEmpty)
    }

    /// The hooks that report tools run beside the agent, so one can be late.
    func testALateToolReportDoesNotReviveAFinishedSession() throws {
        try send("UserPromptSubmit", ["prompt": "x"])
        try send("Stop")
        try send("PreToolUse", bash("ls"))
        XCTAssertEqual(session.phase, .completed)
        XCTAssertNil(session.work.activity)
    }

    // MARK: - Agents and background work

    func testASessionIsNotDoneWhileItsAgentsRun() throws {
        try send("UserPromptSubmit", ["prompt": "Review it"])
        try send("SubagentStart", ["agent_id": "a1", "agent_type": "Explore"])
        try send("PreToolUse", bash("rg cart").merging(["agent_id": "a1", "agent_type": "Explore"]) { $1 })
        XCTAssertEqual(session.work.agents.map(\.name), ["Explore"])
        XCTAssertNil(session.work.activity, "the main agent did nothing itself")

        try send("Stop", ["background_tasks": [
            ["id": "a1", "type": "subagent", "status": "running", "description": "Look around", "agent_type": "Explore"],
            ["id": "a2", "type": "subagent", "status": "running", "description": "Look closer", "agent_type": "Explore"],
        ]])
        XCTAssertEqual(session.phase, .running)
        XCTAssertEqual(session.rowDetail, "Waiting for 2 agents")
        try send("SubagentStop", ["agent_id": "a2", "agent_type": "Explore"])
        XCTAssertEqual(session.rowDetail, "Waiting for 1 agent")

        // Claude Code goes on with a prompt of its own when the agent is done.
        try send("SubagentStop", ["agent_id": "a1", "agent_type": "Explore"])
        try send("UserPromptSubmit", ["prompt": "<task-notification>\n<status>completed</status></task-notification>"])
        XCTAssertEqual(session.phase, .running)
        try send("Stop", ["last_assistant_message": "All good."])
        XCTAssertEqual(session.phase, .completed)
    }

    /// A dev server never ends, and must not keep the session at work forever.
    private let agentTask: [String: Any] = ["background_tasks": [
        ["id": "a1", "type": "subagent", "status": "running", "description": "Look around", "agent_type": "Explore"],
    ]]

    /// The agent's end can arrive before the prompt that goes on with its result.
    func testWorkThatWaitedForAgentsIsTimedAsOne() throws {
        try send("UserPromptSubmit", ["prompt": "Review it"])  // 1 s
        try send("Stop", agentTask)
        clock = 60
        try send("SubagentStop", ["agent_id": "a1"])
        try send("UserPromptSubmit", ["prompt": "<task-notification>done</task-notification>"])
        clock = 70
        try send("Stop")  // 71 s
        XCTAssertEqual(session.work.lastTurn, 70)

        // A background command that ends later is new work.
        clock = 3_000
        try send("UserPromptSubmit", ["prompt": "<task-notification>done</task-notification>"])  // 3001 s
        try send("Stop")
        XCTAssertEqual(session.work.lastTurn, 1)
    }

    /// Claude Code runs agents of its own once a turn is over.
    func testAnAgentThatEndsAfterTheTurnChangesNothing() throws {
        try send("SubagentStop", ["agent_id": "internal"])
        XCTAssertNil(model.state.sessionsByID["s1"], "it does not bring up an unknown session")
        try send("UserPromptSubmit", ["prompt": "x"])
        try send("Stop")
        let ended = session.updatedAt
        try send("SubagentStop", ["agent_id": "internal"])
        XCTAssertEqual(session.phase, .completed)
        XCTAssertEqual(session.updatedAt, ended)
    }

    func testTheLastAgentsRequestDoesNotKeepTheSessionRunning() throws {
        try send("UserPromptSubmit", ["prompt": "x"])
        let ask = UUID().uuidString
        try send("PermissionRequest", bash("rm x").merging(["agent_id": "a1"]) { $1 }, askID: ask)
        try send("Stop", agentTask)
        try send("SubagentStop", ["agent_id": "a1"])
        XCTAssertEqual(session.phase, .waitingForApproval)
        model.ingest([.actionableStateResolved(ActionableStateResolved(
            sessionID: "s1", summary: "Working", timestamp: Date(timeIntervalSince1970: clock + 1), askID: ask
        ))])
        XCTAssertEqual(session.phase, .completed)
    }

    func testCompactingKeepsRequestsAndProgress() throws {
        try send("UserPromptSubmit", ["prompt": "x"])
        try send("PostToolUse", [
            "tool_name": "TaskCreate", "tool_input": ["subject": "Port it"],
            "tool_response": ["task": ["id": "1", "subject": "Port it"]],
        ])
        try send("PermissionRequest", bash("rm x").merging(["agent_id": "a1"]) { $1 })
        try send("SessionStart", ["source": "compact"])
        XCTAssertEqual(session.phase, .waitingForApproval)
        XCTAssertEqual(session.asks.count, 1)
        XCTAssertEqual(session.progressCount, "0/1")
        XCTAssertNotNil(session.work.turnStartedAt)

        try send("SessionStart", ["source": "clear"])
        XCTAssertEqual(session.asks.count, 1, "its hook still waits")
        XCTAssertNil(session.progressCount)
    }

    func testABackgroundCommandDoesNotHoldTheTurnOpen() throws {
        try send("UserPromptSubmit", ["prompt": "Start it"])
        try send("Stop", ["background_tasks": [
            ["id": "b1", "type": "shell", "status": "running", "description": "Dev server", "command": "npm run dev"],
        ]])
        XCTAssertEqual(session.phase, .completed)
        XCTAssertEqual(session.work.commands, ["Dev server"])
    }

    func testTheTurnClockIgnoresContinuations() throws {
        try send("UserPromptSubmit", ["prompt": "x"]) // 1
        try send("PreToolUse", bash("ls")) // 2
        try send("Stop") // 3
        XCTAssertEqual(session.work.lastTurn, 2)
        try send("UserPromptSubmit", ["prompt": "y"]) // 4
        XCTAssertEqual(session.work.turnStartedAt, Date(timeIntervalSince1970: 4))
    }

    // MARK: - Ends that are no success

    func testAnApiErrorIsNotDone() throws {
        try send("UserPromptSubmit", ["prompt": "x"])
        try send("StopFailure", ["error": "rate_limit"])
        XCTAssertEqual(session.phase, .completed)
        XCTAssertNotNil(session.failure)
        XCTAssertEqual(session.rowDetail, session.failure)
        try send("UserPromptSubmit", ["prompt": "again"])
        XCTAssertNil(session.failure)
    }

    func testAnInterruptIsNotDone() throws {
        try send("UserPromptSubmit", ["prompt": "x"])
        try send("Interrupt")
        XCTAssertEqual(session.phase, .idle)
        XCTAssertNil(model.completionCardSession(now: Date(timeIntervalSince1970: clock)))
    }

    // MARK: - Several requests in one session

    func testRequestsQueueUpAndResolveByID() throws {
        try send("UserPromptSubmit", ["prompt": "x"])
        try send("PermissionRequest", bash("first").merging(["agent_id": "a1"]) { $1 }, askID: "one")
        try send("PermissionRequest", bash("second").merging(["agent_id": "a2"]) { $1 }, askID: "two")
        XCTAssertEqual(session.permissionRequest?.id, "one", "what is on screen stays")
        XCTAssertEqual(model.waitingCount, 2)

        clock += 1
        model.ingest([.actionableStateResolved(.init(
            sessionID: "s1", summary: "Working", timestamp: Date(timeIntervalSince1970: clock), askID: "one"
        ))])
        XCTAssertEqual(session.phase, .waitingForApproval)
        XCTAssertEqual(session.permissionRequest?.id, "two")

        // The main turn ends; the agent still waits for its answer.
        try send("Stop", ["background_tasks": [["id": "a2", "type": "subagent", "status": "running"]]])
        XCTAssertEqual(session.phase, .waitingForApproval)
    }

    /// Other agents keep working while one asks.
    func testProgressDoesNotHideARequest() throws {
        try send("UserPromptSubmit", ["prompt": "x"])
        try send("PermissionRequest", bash("rm x").merging(["agent_id": "a1"]) { $1 })
        try send("PreToolUse", bash("ls"))
        XCTAssertEqual(session.phase, .waitingForApproval)
        XCTAssertEqual(session.rowDetail, "wants to run rm x")
    }

    // MARK: - Texts

    func testDurations() {
        XCTAssertEqual(AgentSession.shortDuration(42.4), "42s")
        XCTAssertEqual(AgentSession.shortDuration(120), "2m")
        XCTAssertEqual(AgentSession.shortDuration(185), "3m 5s")
        XCTAssertEqual(AgentSession.shortDuration(4_320), "1h 12m")
    }
}
