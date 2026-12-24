import AppKit

/// Whether the user is already looking at a session: its terminal is the front
/// app and shows the very tab or tmux pane the session runs in.
///
/// Only iTerm2 and Terminal can tell which tab is in front. With any other
/// terminal the answer is no, so that nothing goes unnoticed.
@MainActor
enum SessionVisibility {
    static func isInFront(_ target: JumpTarget?) async -> Bool {
        guard let target, let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              let tty = await frontTTY(of: front) else { return false }
        if let pane = target.tmuxTarget, let socket = target.tmuxSocketPath {
            guard let tmux = TmuxLocator(socket: socket) else { return false }
            return await Task.detached { tmux.terminalsShowing(pane: pane) }.value.contains(tty)
        }
        return target.terminalTTY == tty
    }

    private static func frontTTY(of bundleID: String) async -> String? {
        let question: String
        switch bundleID {
        case TerminalJumpService.iTerm: question = "return tty of current session of current window"
        case TerminalJumpService.terminal: question = "return tty of selected tab of front window"
        default: return nil
        }
        // Asking without the permission would put a system dialog on screen that
        // the user did nothing to cause.
        guard await Task.detached(operation: { mayControl(bundleID) }).value else { return nil }
        return try? await TerminalJumpService.ask(bundleID, question)?.stringValue
    }

    private nonisolated static func mayControl(_ bundleID: String) -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let address = target.aeDesc else { return false }
        return AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, false) == noErr
    }
}
