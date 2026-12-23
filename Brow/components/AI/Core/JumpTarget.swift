import Foundation

/// Where an agent session is running: everything `TerminalJumpService` needs to
/// bring that exact tab or pane to the front.
struct JumpTarget: Codable, Sendable, Equatable {
    /// Bundle id of the terminal app, or `""` when unknown. Inside tmux this is
    /// only a hint: it names whichever terminal started the tmux server.
    var terminalApp: String
    var workspaceName: String
    var paneTitle: String
    var workingDirectory: String?
    /// iTerm2's session UUID. `nil` inside tmux.
    var terminalSessionID: String?
    var terminalTTY: String?
    /// tmux pane id (`%12`), unique for the life of the tmux server.
    var tmuxTarget: String?
    var tmuxSocketPath: String?
    var warpPaneUUID: String?
    var codexThreadID: String?
}

extension JumpTarget {
    /// Builds a target from what the hook reported. The bridge is a loopback port
    /// that any local process can post to, and these values end up in AppleScript
    /// and tmux arguments, so anything that does not have the expected shape is
    /// dropped here. `nil` when nothing usable is left.
    init?(context: AgentBridgeEnvelope.HookRuntimeContextDTO, cwd: String?) {
        let pane = context.tmuxPane.flatMap { $0.wholeMatch(of: /%[0-9]+/) != nil ? $0 : nil }
        let socket = context.tmuxSocket.flatMap { $0.wholeMatch(of: /\/[A-Za-z0-9._\/-]+/) != nil ? $0 : nil }
        let tty = context.tty.flatMap { $0.wholeMatch(of: /\/dev\/tty[A-Za-z0-9]+/) != nil ? $0 : nil }
        let inTmux = pane != nil && socket != nil
        let app = Self.bundleID(terminalProgram: context.terminalApp, bundleID: context.bundleID)
        guard inTmux || tty != nil || !app.isEmpty else { return nil }

        let directory = context.cwd ?? cwd
        let name = ClaudeEventMapping.sessionTitle(cwd: directory)
        self.init(
            terminalApp: app,
            workspaceName: name,
            paneTitle: name,
            workingDirectory: directory,
            // A tmux server keeps the environment of the tab that started it, so
            // inside tmux this id points at an unrelated tab.
            terminalSessionID: inTmux ? nil : Self.sessionUUID(context.terminalSessionID),
            terminalTTY: tty,
            tmuxTarget: inTmux ? pane : nil,
            tmuxSocketPath: inTmux ? socket : nil
        )
    }

    /// `TERM_PROGRAM` is a name each terminal picks for itself and matches neither
    /// the app's display name nor its bundle id, so known values are translated.
    static func bundleID(terminalProgram: String?, bundleID: String?) -> String {
        if let bundleID, bundleID.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil { return bundleID }
        switch terminalProgram {
        case "iTerm.app":      return "com.googlecode.iterm2"
        case "Apple_Terminal": return "com.apple.Terminal"
        case "ghostty":        return "com.mitchellh.ghostty"
        case "WezTerm":        return "com.github.wez.wezterm"
        case "WarpTerminal":   return "dev.warp.Warp-Stable"
        case "vscode":         return "com.microsoft.VSCode"
        case "zed":            return "dev.zed.Zed"
        case "Hyper":          return "co.zeit.hyper"
        case let other? where other.wholeMatch(of: /[A-Za-z0-9-]+(\.[A-Za-z0-9-]+){2,}/) != nil: return other
        default:               return ""
        }
    }

    /// iTerm2 reports `w1t1p0:<UUID>`; its scripting interface knows only the UUID.
    private static func sessionUUID(_ raw: String?) -> String? {
        guard let last = raw?.split(separator: ":").last else { return nil }
        return UUID(uuidString: String(last))?.uuidString
    }
}
