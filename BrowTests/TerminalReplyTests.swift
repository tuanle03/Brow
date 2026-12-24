import XCTest
@testable import Brow

final class TerminalReplyTests: XCTestCase {
    func testOnlyClaudeInTheForegroundGetsText() {
        let shell = "Ss   -zsh\nS+   /Users/x/.local/bin/claude --resume\nS    node server.js"
        XCTAssertTrue(TerminalReply.isClaudeInFront(processList: shell))
        XCTAssertTrue(TerminalReply.isClaudeInFront(processList: "S+   node /opt/lib/node_modules/@anthropic-ai/claude-code/cli.js"))
        // Claude Code suspended with Ctrl-Z, or gone: Return would run the text.
        XCTAssertFalse(TerminalReply.isClaudeInFront(processList: "Ss+  -zsh\nT    claude"))
        XCTAssertFalse(TerminalReply.isClaudeInFront(processList: "S+   vim claude.md"))
        XCTAssertFalse(TerminalReply.isClaudeInFront(processList: "S+   node server.js"))
        XCTAssertFalse(TerminalReply.isClaudeInFront(processList: ""))
    }

    func testAReplyIsOneLineOfPlainText() {
        XCTAssertEqual(TerminalReply.singleLine("one\ntwo\r\n\u{1b}[31mred\u{3}"), "one two   [31mred")
        XCTAssertEqual(TerminalReply.appleScriptLiteral(#"say "hi" \ bye"#), #""say \"hi\" \\ bye""#)
    }

    func testTmuxGetsTheLastSemicolon() {
        XCTAssertEqual(TmuxLocator.literal("one; two;"), #"one; two\;"#)
        XCTAssertEqual(TmuxLocator.literal("one; two"), "one; two")
    }

    @MainActor
    func testOnlyReachableTerminalsOfferAReply() {
        func target(_ app: String, tmux: String? = nil, tty: String? = "/dev/ttys001") -> JumpTarget {
            var target = JumpTarget(terminalApp: app, workspaceName: "", paneTitle: "", tmuxTarget: tmux, tmuxSocketPath: tmux.map { _ in "/tmp/s" })
            target.terminalTTY = tty
            return target
        }
        XCTAssertTrue(TerminalReply.isPossible(for: target("com.googlecode.iterm2")))
        XCTAssertTrue(TerminalReply.isPossible(for: target("com.mitchellh.ghostty", tmux: "%1")))
        XCTAssertFalse(TerminalReply.isPossible(for: target("com.mitchellh.ghostty")))
        XCTAssertFalse(TerminalReply.isPossible(for: nil))
    }
}
