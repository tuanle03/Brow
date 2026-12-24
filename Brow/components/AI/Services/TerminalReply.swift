import Foundation

/// Sends a prompt to a session by typing it into the terminal it runs in.
@MainActor
enum TerminalReply {
    /// Whether the session runs somewhere Brow can type. Others get no reply field.
    static func isPossible(for target: JumpTarget?) -> Bool {
        guard let target else { return false }
        if target.tmuxTarget != nil { return target.tmuxSocketPath != nil }
        return target.terminalTTY != nil && target.terminalApp == TerminalJumpService.iTerm
    }

    /// Returns whether the text was sent. If not, the panel shows why.
    static func send(_ text: String, to session: AgentSession) async -> Bool {
        do {
            guard let target = session.jumpTarget else { throw notReachable }
            try await type(singleLine(text), into: target)
            return true
        } catch {
            AIAppModel.shared.showNotice((error as? TerminalJumpService.Failure)?.message ?? error.localizedDescription)
            return false
        }
    }

    private static func type(_ text: String, into target: JumpTarget) async throws {
        if let pane = target.tmuxTarget, let socket = target.tmuxSocketPath {
            guard let tmux = TmuxLocator(socket: socket) else { throw notReachable }
            guard let tty = await Task.detached(operation: { tmux.tty(of: pane) }).value else { throw notReachable }
            try await requireClaude(on: tty)
            guard await Task.detached(operation: { tmux.type(text, into: pane) }).value else { throw notReachable }
            // Claude Code takes a Return that comes with the text for part of a paste.
            try await Task.sleep(for: .milliseconds(200))
            guard await Task.detached(operation: { tmux.pressReturn(in: pane) }).value else { throw notReachable }
            return
        }
        guard let tty = target.terminalTTY, target.terminalApp == TerminalJumpService.iTerm else { throw notReachable }
        try await requireClaude(on: tty)
        // ASCII 13 is what the Return key sends; `write text` on its own ends in a
        // line feed, which Claude Code takes for a new line in the prompt.
        let sent = try await TerminalJumpService.script(for: TerminalJumpService.iTerm, """
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(tty)" then
                            tell s to write text \(appleScriptLiteral(text)) newline no
                            delay 0.2
                            tell s to write text (ASCII character 13) newline no
                            return true
                        end if
                    end repeat
                end repeat
            end repeat
            return false
            """)
        guard sent else { throw notReachable }
    }

    private static var notReachable: TerminalJumpService.Failure {
        .init(message: String(localized: "This session's terminal can't be reached, so nothing was sent."))
    }

    /// The text ends with Return. In a shell that would run it as a command, so
    /// it is only sent while Claude Code is what reads the terminal's input.
    private static func requireClaude(on tty: String) async throws {
        guard await Task.detached(operation: { isClaude(inFrontOn: tty) }).value else {
            throw TerminalJumpService.Failure(
                message: String(localized: "Claude Code isn't waiting for input in that terminal, so nothing was sent.")
            )
        }
    }

    private nonisolated static func isClaude(inFrontOn tty: String) -> Bool {
        let ps = Process()
        let output = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-o", "stat=,command=", "-t", String(tty.dropFirst("/dev/".count))]
        ps.standardOutput = output
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return false }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        return isClaudeInFront(processList: String(decoding: data, as: UTF8.self))
    }

    /// `ps` marks the processes that read the terminal's input with a `+`.
    nonisolated static func isClaudeInFront(processList: String) -> Bool {
        processList.split(separator: "\n").contains { line in
            let columns = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard columns.count == 2, columns[0].contains("+") else { return false }
            let words = columns[1].split(separator: " ")
            let program = words.first.map { ($0 as NSString).lastPathComponent } ?? ""
            if program == "claude" { return true }
            // An npm install runs as `node …/claude-code/cli.js`.
            return ["node", "bun"].contains(program) && words.dropFirst().first?.contains("claude") == true
        }
    }

    /// A line break would send the text early.
    nonisolated static func singleLine(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            CharacterSet.newlines.contains($0) || CharacterSet.controlCharacters.contains($0) ? " " : $0
        })).trimmingCharacters(in: .whitespaces)
    }

    nonisolated static func appleScriptLiteral(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
