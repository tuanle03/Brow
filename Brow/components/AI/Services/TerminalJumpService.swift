import AppKit
import Foundation

/// Brings the exact tab or tmux pane an AI session runs in to the front.
///
/// iTerm2 and Terminal are scriptable, so their tabs are found by id or tty.
/// Other terminals offer no such lookup; for those the app itself is brought
/// forward. Values in `JumpTarget` are shape-checked when it is built, which is
/// what makes interpolating them into scripts below safe.
@MainActor
enum TerminalJumpService {
    static let iTerm = "com.googlecode.iterm2"
    static let terminal = "com.apple.Terminal"

    struct Failure: Error { let message: String }

    /// Returns whether the session is now in front. On failure the reason is
    /// shown in the panel.
    @discardableResult
    static func jump(to session: AgentSession) async -> Bool {
        do {
            guard let target = session.jumpTarget else {
                throw Failure(message: String(localized: "Brow doesn't know where this session runs yet. Send it a prompt, then try again."))
            }
            try await open(target)
            AISoundEffects.play(.jump)
            return true
        } catch {
            let message = (error as? Failure)?.message ?? error.localizedDescription
            AIAppModel.shared.showNotice(message)
            AISoundEffects.play(.jumpFailed)
            return false
        }
    }

    // MARK: - Routing

    private static func open(_ target: JumpTarget) async throws {
        if let pane = target.tmuxTarget, let socket = target.tmuxSocketPath {
            try await openTmux(pane: pane, socket: socket, hint: target.terminalApp)
        } else if target.terminalApp == iTerm, let id = target.terminalSessionID {
            guard try await focusITerm(where: "id of s is \"\(id)\"") else { throw tabClosed }
        } else if let tty = target.terminalTTY, try await focusTab(tty: tty) {
            return
        } else {
            try await bringForward(bundleID: target.terminalApp)
        }
    }

    private static func openTmux(pane: String, socket: String, hint: String) async throws {
        guard let tmux = TmuxLocator(socket: socket) else {
            throw Failure(message: String(localized: "tmux isn't available, so Brow can't reach this session."))
        }
        switch await Task.detached(operation: { tmux.reveal(pane: pane) }).value {
        case .missing:
            throw Failure(message: String(localized: "This session's tmux pane is closed."))
        case .detached:
            try await openTab(running: tmux.attachCommand(pane: pane))
        case let .attached(tty, pid):
            if try await focusTab(tty: tty) { return }
            try await bringForward(bundleID: owningApp(of: pid)?.bundleIdentifier ?? hint)
        }
    }

    private static var tabClosed: Failure {
        Failure(message: String(localized: "This session's terminal tab is closed."))
    }

    // MARK: - Scriptable terminals

    /// Looks for the tty in whichever scriptable terminals are running. Never
    /// launches one just to ask.
    private static func focusTab(tty: String) async throws -> Bool {
        if isRunning(iTerm), try await focusITerm(where: "tty of s is \"\(tty)\"") { return true }
        guard isRunning(terminal) else { return false }
        let found = try await script(for: terminal, """
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(tty)" then
                        if miniaturized of w then set miniaturized of w to false
                        set selected of t to true
                        set index of w to 1
                        return true
                    end if
                end repeat
            end repeat
            return false
            """)
        if found { try await bringForward(bundleID: terminal) }
        return found
    }

    private static func focusITerm(where condition: String) async throws -> Bool {
        guard isRunning(iTerm) else { return false }
        let found = try await script(for: iTerm, """
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if \(condition) then
                            if miniaturized of w then set miniaturized of w to false
                            select w
                            tell t to select
                            tell s to select
                            return true
                        end if
                    end repeat
                end repeat
            end repeat
            return false
            """)
        if found { try await bringForward(bundleID: iTerm) }
        return found
    }

    private static func openTab(running command: String) async throws {
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: iTerm) != nil {
            _ = try await script(for: iTerm, """
                if (count of windows) is 0 then
                    create window with default profile command "\(command)"
                else
                    tell current window to create tab with default profile command "\(command)"
                end if
                return true
                """)
            try await bringForward(bundleID: iTerm)
        } else {
            _ = try await script(for: terminal, """
                do script "\(command)"
                return true
                """)
            try await bringForward(bundleID: terminal)
        }
    }

    /// Runs `body` against the app and returns its boolean result.
    ///
    /// `body` selects the tab but does not say `activate`: AppleScript would then
    /// wait on Brow's own event queue until the switch happened. `bringForward`
    /// does the same without waiting.
    static func script(for bundleID: String, _ body: String) async throws -> Bool {
        try await ask(bundleID, body)?.booleanValue ?? false
    }

    static func ask(_ bundleID: String, _ body: String) async throws -> NSAppleEventDescriptor? {
        do {
            return try await AppleScriptHelper.execute("""
                with timeout of 10 seconds
                tell application id "\(bundleID)"
                \(body)
                end tell
                end timeout
                """)
        } catch let error as NSError {
            // errAEEventNotPermitted: the user declined the Automation prompt.
            if error.userInfo[NSAppleScript.errorNumber] as? Int == -1743 {
                let name = displayName(bundleID)
                throw Failure(message: String(localized: "Allow Brow to control \(name) in System Settings → Privacy & Security → Automation."))
            }
            throw Failure(message: error.userInfo[NSAppleScript.errorMessage] as? String ?? error.localizedDescription)
        }
    }

    // MARK: - Any other app

    private static func bringForward(bundleID: String) async throws {
        guard !bundleID.isEmpty else {
            throw Failure(message: String(localized: "Brow can't tell which terminal this session runs in."))
        }
        guard isRunning(bundleID), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw Failure(message: String(localized: "\(displayName(bundleID)) isn't running."))
        }
        // Not `NSRunningApplication.activate()`: since macOS 14 that is only a
        // request, and Brow is never the active app it would have to come from.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private static func displayName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return url.deletingPathExtension().lastPathComponent
    }

    /// The nearest ancestor of `pid` that is a regular app: the terminal whose
    /// window a tmux client was started in.
    private static func owningApp(of pid: pid_t) -> NSRunningApplication? {
        var pid = pid
        for _ in 0..<12 where pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular { return app }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            pid = pid_t(info.pbi_ppid)
        }
        return nil
    }
}
