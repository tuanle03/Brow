import Foundation

/// Runtime hints captured at hook-invocation time (impossible from inline curl).
struct HookRuntimeContext: Codable {
    var terminalApp: String?
    var bundleID: String?
    var tty: String?
    var terminalSessionID: String?
    var tmuxSocket: String?
    var tmuxPane: String?
    var cwd: String?

    static func capture(environment: [String: String] = ProcessInfo.processInfo.environment) -> HookRuntimeContext {
        HookRuntimeContext(
            terminalApp: environment["TERM_PROGRAM"],
            bundleID: environment["__CFBundleIdentifier"],
            tty: controllingTTY(),
            terminalSessionID: environment["TERM_SESSION_ID"] ?? environment["ITERM_SESSION_ID"],
            // TMUX is "<socket path>,<server pid>,<session index>".
            tmuxSocket: environment["TMUX"]?.split(separator: ",").first.map(String.init),
            tmuxPane: environment["TMUX_PANE"],
            // The hook's own directory follows the agent's `cd`; the project does not.
            cwd: environment["CLAUDE_PROJECT_DIR"] ?? FileManager.default.currentDirectoryPath
        )
    }

    /// The agent pipes the hook's stdio, so `ttyname` on a descriptor finds
    /// nothing. Ask the kernel for the controlling terminal instead, going up the
    /// process tree in case the hook was started in a session of its own.
    private static func controllingTTY() -> String? {
        var pid = getpid()
        for _ in 0..<10 where pid > 1 {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
            let device = info.kp_eproc.e_tdev
            if device != -1, let name = devname(device, S_IFCHR) {
                return "/dev/" + String(cString: name)
            }
            pid = info.kp_eproc.e_ppid
        }
        return nil
    }
}
