import XCTest
@testable import Brow

/// Tests `ClaudeEventMapping.mapClaudeEvent`, the adapter from Brow's
/// existing decoded Claude Code hook payloads (`ClaudeCodeIncomingEvent`)
/// into the `AgentEvent`s the `SessionState` reducer consumes.
///
/// The JSON below is the same fixture committed at
/// `BrowTests/Fixtures/claude_permission_request.json`, embedded here as a
/// string literal rather than loaded via `Bundle(for:)`. Classic PBXGroup
/// targets need an explicit Copy Bundle Resources phase entry for a test
/// bundle to see a fixture file at runtime, which is more wiring than this
/// one small JSON body is worth — the on-disk file stays as the readable,
/// diffable source of truth; this literal is a byte-for-byte copy of it.
final class ClaudeEventMappingTests: XCTestCase {
    // Mirrors BrowTests/Fixtures/claude_permission_request.json.
    private static let permissionRequestJSON = """
    {
      "hook_event_name": "PermissionRequest",
      "session_id": "sess-abc123",
      "tool_name": "Edit",
      "tool_input": {
        "file_path": "/Users/tuan/project/foo.swift",
        "old_string": "let a = 1",
        "new_string": "let a = 2"
      },
      "tool_use_id": "toolu_01ABC",
      "project_dir": "/Users/tuan/project",
      "cwd": "/Users/tuan/project",
      "permission_mode": "default",
      "permission_suggestions": [
        {
          "type": "addRules",
          "destination": "session",
          "behavior": "allow",
          "rules": [
            { "toolName": "Edit", "ruleContent": "/Users/tuan/project/**" }
          ]
        },
        {
          "type": "setMode",
          "destination": "session",
          "mode": "acceptEdits"
        }
      ]
    }
    """

    private static let sessionStartJSON = """
    {
      "hook_event_name": "SessionStart",
      "session_id": "sess-abc123",
      "cwd": "/Users/tuan/project",
      "project_dir": "/Users/tuan/project",
      "source": "startup",
      "model": "claude-opus-4"
    }
    """

    func testPermissionRequestMapsToPermissionRequested() throws {
        let data = try XCTUnwrap(Self.permissionRequestJSON.data(using: .utf8))
        let incoming = try XCTUnwrap(ClaudeCodeIncomingEvent.decode(from: data))
        guard case .permissionRequest = incoming.event else {
            return XCTFail("Fixture did not decode as .permissionRequest — got \(incoming.event)")
        }

        let events = ClaudeEventMapping.mapClaudeEvent(incoming, context: nil)

        XCTAssertEqual(events.count, 1)
        guard case let .permissionRequested(payload)? = events.first else {
            return XCTFail("Expected exactly one .permissionRequested event, got \(events)")
        }
        XCTAssertEqual(payload.sessionID, "sess-abc123")
        XCTAssertEqual(payload.request.toolName, "Edit")
        XCTAssertEqual(payload.request.affectedPath, "/Users/tuan/project/foo.swift")
        XCTAssertEqual(payload.request.suggestedUpdates.count, 2)
    }

    // Task 2.8b fix round 1: `permissionSummary`'s unmatched-tool fallback
    // (the full "wants to run X" sentence) and `activityDescription`'s
    // unmatched-tool fallback (bare tool name) must stay independently
    // correct — a prior change collapsed both onto one shared function
    // and silently degraded the approval-card summary for any unlisted
    // tool (NotebookEdit, mcp__* tools, ...) to a bare tool name.
    private static let unlistedToolPermissionRequestJSON = """
    {
      "hook_event_name": "PermissionRequest",
      "session_id": "sess-nb1",
      "tool_name": "NotebookEdit",
      "tool_input": {},
      "tool_use_id": "toolu_nb1",
      "project_dir": "/Users/tuan/project",
      "cwd": "/Users/tuan/project",
      "permission_mode": "default"
    }
    """

    func testPermissionSummaryForUnlistedToolIsFullSentence() throws {
        let data = try XCTUnwrap(Self.unlistedToolPermissionRequestJSON.data(using: .utf8))
        let incoming = try XCTUnwrap(ClaudeCodeIncomingEvent.decode(from: data))

        let events = ClaudeEventMapping.mapClaudeEvent(incoming, context: nil)

        XCTAssertEqual(events.count, 1)
        guard case let .permissionRequested(payload)? = events.first else {
            return XCTFail("Expected exactly one .permissionRequested event, got \(events)")
        }
        // Unmatched tool (not in the Bash/Edit/Write/.../Task switch) must
        // fall through to the full sentence, NOT degrade to a bare tool
        // name — that's the regression the review caught.
        XCTAssertEqual(payload.request.summary, "Claude Code wants to run NotebookEdit.")
    }

    func testActivityDescriptionForUnlistedToolIsBareToolName() {
        // The chip/activity flavor keeps item 2's fix: unmatched tools show
        // the tool name, matching `ClaudeCodeStore.formatToolActivity`.
        XCTAssertEqual(
            ClaudeEventMapping.activityDescription(toolName: "NotebookEdit", toolInput: [:]),
            "NotebookEdit"
        )
    }

    func testSessionStartMapsToSessionStarted() throws {
        let data = try XCTUnwrap(Self.sessionStartJSON.data(using: .utf8))
        let incoming = try XCTUnwrap(ClaudeCodeIncomingEvent.decode(from: data))
        guard case .sessionStart = incoming.event else {
            return XCTFail("Fixture did not decode as .sessionStart — got \(incoming.event)")
        }

        let events = ClaudeEventMapping.mapClaudeEvent(incoming, context: nil)

        XCTAssertEqual(events.count, 1)
        guard case let .sessionStarted(payload)? = events.first else {
            return XCTFail("Expected exactly one .sessionStarted event, got \(events)")
        }
        XCTAssertEqual(payload.sessionID, "sess-abc123")
        XCTAssertEqual(payload.tool, .claudeCode)
        XCTAssertEqual(payload.title, "project")
        XCTAssertEqual(payload.initialPhase, .idle)
        XCTAssertNotEqual(payload.keepsTurn, true)
    }

    func testCompactingKeepsTheTurn() throws {
        let json = #"{"hook_event_name":"SessionStart","session_id":"s","source":"compact","cwd":"/tmp/p"}"#
        let incoming = try XCTUnwrap(ClaudeCodeIncomingEvent.decode(from: Data(json.utf8)))
        guard case let .sessionStarted(payload)? = ClaudeEventMapping.mapClaudeEvent(incoming, context: nil).first else {
            return XCTFail("Expected .sessionStarted")
        }
        XCTAssertEqual(payload.keepsTurn, true)
    }

    // MARK: - What a session is about

    @MainActor
    private func fold(_ hooks: [[String: Any]], into model: AIAppModel) throws {
        for (second, hook) in hooks.enumerated() {
            let data = try JSONSerialization.data(withJSONObject: hook.merging(["session_id": "s", "cwd": "/tmp/shop"]) { a, _ in a })
            let decoded = try XCTUnwrap(ClaudeCodeIncomingEvent.decode(from: data))
            let stamped = ClaudeCodeIncomingEvent(
                receivedAt: Date(timeIntervalSince1970: Double(second)), hookName: decoded.hookName,
                event: decoded.event, rawJSON: decoded.rawJSON
            )
            model.ingest(ClaudeEventMapping.mapClaudeEvent(stamped, context: nil))
        }
    }

    private func prompt(_ text: String) -> [String: Any] {
        ["hook_event_name": "UserPromptSubmit", "prompt": text]
    }

    /// `UserPromptSubmit` also fires for turns Claude Code starts on its own.
    /// Those keep the session running but are not something the user asked.
    @MainActor
    func testPromptsClaudeCodeSendsItselfAreNotTheUsers() throws {
        let injected = [
            "<task-notification>\n<task-id>b1</task-id>",
            "<agent-message from=\"a1\">\n[Subagent hand-back]",
            "  <system-reminder>\nnote",
            "[SYSTEM NOTIFICATION - NOT USER INPUT]\nThis is an automated event",
        ]
        for text in injected {
            let model = AIAppModel()
            try fold([prompt(text)], into: model)
            let onlyInjected = try XCTUnwrap(model.state.sessionsByID["s"])
            XCTAssertEqual(onlyInjected.phase, .running, text)
            XCTAssertEqual(onlyInjected.rowTitle, "shop", text)
            XCTAssertFalse(onlyInjected.rowDetail.contains("<"), text)

            try fold([prompt("Fix rounding"), prompt("Add tests"), prompt(text)], into: model)
            let session = try XCTUnwrap(model.state.sessionsByID["s"])
            XCTAssertEqual(session.rowTitle, "Fix rounding", text)
            XCTAssertEqual(session.rowDetail, "You: Add tests", text)
        }
    }

    @MainActor
    func testUserPromptsThatLookLikeMarkupAreKept() throws {
        let model = AIAppModel()
        try fold([prompt("<button> is misaligned, fix it")], into: model)
        XCTAssertEqual(model.state.sessionsByID["s"]?.rowTitle, "<button> is misaligned, fix it")
    }

    @MainActor
    func testFinishedSessionShowsWhatClaudeAnswered() throws {
        let model = AIAppModel()
        try fold([
            prompt("Fix rounding"),
            ["hook_event_name": "Stop", "last_assistant_message": "\n## **Fixed** in `cart.rb`\n\nDetails follow."],
        ], into: model)
        let session = try XCTUnwrap(model.state.sessionsByID["s"])
        XCTAssertEqual(session.phase, .completed)
        XCTAssertEqual(session.rowDetail, "Fixed in cart.rb")
    }

    @MainActor
    func testTitlePrefersTheUsersNameThenTheGeneratedOne() throws {
        let model = AIAppModel()
        model.setGeneratedTitle("Ghost", sessionID: "s")
        XCTAssertTrue(model.state.sessionsByID.isEmpty, "a title alone must not create a session")

        try fold([prompt("https://example.com/requests/281 look at this")], into: model)
        let before = model.state.sessionsByID["s"]?.updatedAt
        model.setGeneratedTitle("Budget request 281", sessionID: "s")
        XCTAssertEqual(model.state.sessionsByID["s"]?.rowTitle, "Budget request 281")
        XCTAssertEqual(model.state.sessionsByID["s"]?.updatedAt, before, "a title is not activity")

        var renamed = prompt("next"); renamed["session_title"] = "Q3 budget"
        try fold([renamed], into: model)
        model.setGeneratedTitle("Budget request 281", sessionID: "s")
        XCTAssertEqual(model.state.sessionsByID["s"]?.rowTitle, "Q3 budget")

        try fold([["hook_event_name": "SessionStart", "source": "compact", "session_title": "Q3 budget"]], into: model)
        XCTAssertEqual(model.state.sessionsByID["s"]?.claudeMetadata?.lastUserPrompt, "next", "compacting keeps what is known")
    }

    func testGeneratedTitleIsReadFromTheEndOfTheTranscript() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(ClaudeTranscript.generatedTitle(path: url.path), "missing file")

        let filler = #"{"type":"user","message":{"content":"talks about \"type\":\"ai-title\" itself"}}"# + "\n"
        let title = { (text: String) in #"{"type":"ai-title","aiTitle":"\#(text)","sessionId":"s"}"# + "\n" }
        var text = title("Old") + String(repeating: filler, count: 20_000)
        try Data(text.utf8).write(to: url)
        XCTAssertNil(ClaudeTranscript.generatedTitle(path: url.path), "only the end of a long file is read")

        text += title("Trước") + title("Checkout — làm tròn") + filler + #"{"type":"ai-title","aiTi"#
        try Data(text.utf8).write(to: url)
        XCTAssertEqual(ClaudeTranscript.generatedTitle(path: url.path), "Checkout — làm tròn")
    }
}
