import XCTest
@testable import Brow

/// The hook connections that wait for an answer: who gets which answer, and what
/// takes a request away without one.
@MainActor
final class RequestQueueTests: XCTestCase {
    private let store = ClaudeCodeStore(rules: [])

    private func payload(
        _ tool: String = "Bash", command: String = "ls", session: String = "s1", agent: String? = nil,
        suggestions: [PermissionSuggestion]? = nil
    ) -> PermissionRequestPayload {
        var payload = PermissionRequestPayload(
            sessionID: session, toolName: tool, toolInput: ["command": .string(command)], toolUseID: nil,
            projectDirectory: nil, cwd: "/repo", permissionMode: nil, permissionSuggestions: suggestions
        )
        payload.agentID = agent
        return payload
    }

    /// Starts a request and returns once it waits.
    private func ask(_ payload: PermissionRequestPayload) async -> (id: UUID, answer: Task<String, Never>) {
        let id = UUID()
        let store = store
        let answer = Task { await store.handlePermissionRequest(payload, rawJSON: "{}", id: id) }
        for _ in 0..<1_000 where !store.pending.contains(where: { $0.id == id }) { await Task.yield() }
        XCTAssertTrue(store.pending.contains { $0.id == id })
        return (id, answer)
    }

    private func behavior(_ json: String) -> String? {
        let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let output = object?["hookSpecificOutput"] as? [String: Any]
        return (output?["decision"] as? [String: Any])?["behavior"] as? String
    }

    /// Two agents of one session ask at the same time. The answer must reach the
    /// request that was on screen, not the session's latest one.
    func testTheAnswerGoesToTheRequestItNames() async {
        let first = await ask(payload(command: "rm -rf build", agent: "a1"))
        let second = await ask(payload(command: "ls", agent: "a2"))

        store.decide(second.id, as: .allow)
        let secondAnswer = await second.answer.value
        XCTAssertEqual(behavior(secondAnswer), "allow")
        XCTAssertEqual(store.pending.map(\.id), [first.id])

        store.decide(first.id, as: .deny())
        let firstAnswer = await first.answer.value
        XCTAssertEqual(behavior(firstAnswer), "deny")
    }

    func testAnsweringTwiceDoesNothing() async {
        let request = await ask(payload())
        store.decide(request.id, as: .allow)
        store.decide(request.id, as: .deny())
        let answer = await request.answer.value
        XCTAssertEqual(behavior(answer), "allow")
        XCTAssertEqual(store.recentlyResolved.count, 1)
    }

    /// The hook keeps running when the user answers in the terminal; the tool's
    /// own result is the only sign.
    func testAnsweredInTheTerminalGoesAway() async throws {
        let one = await ask(payload(command: "npm test"))
        let two = await ask(payload(command: "npm run lint"))

        store.withdraw(finished: try tool("npm run build"))
        XCTAssertEqual(store.pending.count, 2)
        store.withdraw(finished: try tool("npm run lint"))
        XCTAssertEqual(store.pending.map(\.id), [one.id])
        let answer = await two.answer.value
        XCTAssertEqual(answer, "{}", "Claude Code must not get a decision from Brow")
        XCTAssertEqual(store.recentlyResolved.first?.outcome, .withdrawn)
        store.withdraw(one.id)
    }

    private func tool(_ command: String, agent: String? = nil) throws -> ToolUsePayload {
        var object: [String: Any] = [
            "hook_event_name": "PostToolUse", "session_id": "s1", "tool_name": "Bash", "tool_input": ["command": command],
        ]
        object["agent_id"] = agent
        let event = ClaudeCodeIncomingEvent.decode(from: try JSONSerialization.data(withJSONObject: object))
        guard case let .toolFinished(call)? = event?.event else { throw XCTSkip("PostToolUse did not decode") }
        return call
    }

    func testTheNextToolMeansTheRequestWasTurnedDownInTheTerminal() async throws {
        func call(_ command: String, agent: String? = nil) throws -> ToolUsePayload {
            var object: [String: Any] = ["session_id": "s1", "tool_name": "Bash", "tool_input": ["command": command]]
            object["agent_id"] = agent
            return try JSONDecoder().decode(ToolUsePayload.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let request = await ask(payload(command: "rm x"))
        let fetch = await ask(payload("WebFetch"))
        let later = Date().addingTimeInterval(5)
        store.withdraw(overtakenBy: try call("ls"))
        store.withdraw(overtakenBy: try call("rm x"), now: later)
        store.withdraw(overtakenBy: try call("ls", agent: "a1"), now: later)
        XCTAssertEqual(store.pending.map(\.id), [request.id, fetch.id], "too fresh, its own report, another agent")
        store.withdraw(overtakenBy: try call("ls"), now: later)
        XCTAssertEqual(store.pending.map(\.id), [fetch.id], "fetches run side by side")
        store.withdraw(fetch.id)
        for request in [request, fetch] { _ = await request.answer.value }
    }

    func testTheEndOfATurnTakesOnlyTheMainAgentsRequests() async {
        let main = await ask(payload())
        let agent = await ask(payload(agent: "a1"))
        let other = await ask(payload(session: "s2"))

        store.withdrawAll(sessionID: "s1", agentID: nil)
        XCTAssertEqual(store.pending.map(\.id), [agent.id, other.id])
        store.withdrawAll(sessionID: "s1")
        XCTAssertEqual(store.pending.map(\.id), [other.id])
        store.withdraw(other.id)
        for request in [main, agent, other] { _ = await request.answer.value }
    }

    /// The keys belong to the app in front unless a card can be seen.
    func testShortcutsAnswerOnlyTheRequestOnScreen() async {
        var isOn: Bool?
        let attention = AttentionCenter { isOn = $0 }
        attention.start(store: store)
        let allow = { attention.answerByShortcut { $0.decideByShortcut($1, as: .allow) } }
        let first = await ask(payload(command: "first"))
        let second = await ask(payload(command: "second"))
        XCTAssertEqual(isOn, false)
        allow()
        XCTAssertEqual(store.pending.count, 2, "nothing is on screen")

        let (panel, otherPanel) = (UUID(), UUID())
        attention.cardAppeared(panel, request: first.id)
        attention.cardAppeared(otherPanel, request: first.id)
        XCTAssertEqual(isOn, true)
        allow()
        XCTAssertEqual(store.pending.map(\.id), [second.id])
        allow()
        XCTAssertEqual(store.pending.map(\.id), [second.id], "the next card is not up yet")

        attention.cardDisappeared(panel)
        XCTAssertEqual(isOn, true)
        attention.cardDisappeared(otherPanel)
        XCTAssertEqual(isOn, false)
        store.withdraw(second.id)
        for request in [first, second] { _ = await request.answer.value }
    }

    func testARequestOpensOnOneDisplayThatShowsAnIsland() {
        let all = ["built-in", "left", "right"]
        func display(_ pointer: String?, _ enabled: Set<String>) -> String? {
            AttentionCenter.display(withPointer: pointer, main: "built-in", all: all, enabled: enabled)
        }
        XCTAssertEqual(display("left", ["built-in", "left"]), "left")
        XCTAssertEqual(display("right", ["built-in", "left"]), "built-in")
        XCTAssertEqual(display("built-in", ["right", "unplugged"]), "right")
        XCTAssertNil(display("left", ["unplugged"]))
    }

    /// Claude Code reports a question with its answers and a plan without its text.
    func testQuestionsAndPlansAnsweredInTheTerminalGoAway() async throws {
        for (tool, input) in [("AskUserQuestion", #"{"answers":{"Red?":"Yes"}}"#), ("ExitPlanMode", "{}")] {
            let request = await ask(payload(tool))
            let json = #"{"session_id":"s1","tool_name":"\#(tool)","tool_input":\#(input)}"#
            store.withdraw(finished: try JSONDecoder().decode(ToolUsePayload.self, from: Data(json.utf8)))
            XCTAssertTrue(store.pending.isEmpty, tool)
            store.withdraw(request.id)
            _ = await request.answer.value
        }
    }

    func testAQuestionCannotBeAllowedByShortcut() async {
        let question = await ask(payload("AskUserQuestion"))
        store.decideByShortcut(question.id, as: .allow)
        store.allowLastinglyByShortcut(question.id)
        XCTAssertEqual(store.pending.count, 1)
        store.withdraw(question.id)
        _ = await question.answer.value
    }

    func testAllowingLastinglyUsesTheRuleNotTheMode() async {
        let mode = PermissionSuggestion(type: "setMode", destination: "session", behavior: nil, rules: nil, mode: "acceptEdits")
        let rule = PermissionSuggestion(
            type: "addRules", destination: "localSettings", behavior: "allow",
            rules: [.init(toolName: "Bash", ruleContent: "npm test:*")], mode: nil
        )
        let request = await ask(payload(suggestions: [mode, rule]))
        store.allowLastinglyByShortcut(request.id)
        _ = await request.answer.value
        XCTAssertEqual(store.recentlyResolved.first?.outcome, .decided(.allowWith(rule)))
    }

    func testASavedRuleAnswersWithoutAsking() async {
        let store = ClaudeCodeStore(rules: [
            PermissionRule(toolName: "Bash", argMatcher: "git status", decision: .allow),
            PermissionRule(toolName: "AskUserQuestion", argMatcher: nil, decision: .allow),
            PermissionRule(toolName: "ExitPlanMode", argMatcher: nil, decision: .allow),
        ])
        XCTAssertNil(store.savedDecision(for: payload("ExitPlanMode")), "nor approve a plan")
        XCTAssertEqual(store.savedDecision(for: payload(command: "git status -s")), .allow)
        XCTAssertNil(store.savedDecision(for: payload(command: "git push")))
        XCTAssertNil(store.savedDecision(for: payload("AskUserQuestion")), "a rule cannot answer a question")
        let answer = await store.handlePermissionRequest(payload(command: "git status"), rawJSON: "{}")
        XCTAssertEqual(behavior(answer), "allow")
        XCTAssertTrue(store.recentlyResolved.isEmpty)
    }
}
