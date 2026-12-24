import Foundation

/// Runtime hints captured at hook-invocation time (impossible from inline curl).
struct HookRuntimeContext: Codable {
    var terminalApp: String?
    var bundleID: String?
    var tty: String?
    /// The process that runs the hook, such as Claude Code.
    var agentPID: Int32?
    var terminalSessionID: String?
    var tmuxSocket: String?
    var tmuxPane: String?
    var cwd: String?

    static func capture(environment: [String: String] = ProcessInfo.processInfo.environment) -> HookRuntimeContext {
        HookRuntimeContext(
            terminalApp: environment["TERM_PROGRAM"],
            bundleID: environment["__CFBundleIdentifier"],
            tty: controllingTTY(),
            agentPID: agentPID(),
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
            guard let info = process(pid) else { return nil }
            let device = info.kp_eproc.e_tdev
            if device != -1, let name = devname(device, S_IFCHR) {
                return "/dev/" + String(cString: name)
            }
            pid = info.kp_eproc.e_ppid
        }
        return nil
    }

    /// The parent, past the shell an agent may start a hook with.
    private static func agentPID() -> Int32? {
        var pid = getppid()
        for _ in 0..<3 {
            guard pid > 1, var info = process(pid) else { return nil }
            let name = withUnsafeBytes(of: &info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard ["sh", "bash", "zsh", "dash", "fish"].contains(name) else { return pid }
            pid = info.kp_eproc.e_ppid
        }
        return nil
    }

    private static func process(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        return sysctl(&query, 4, &info, &size, nil, 0) == 0 && size > 0 ? info : nil
    }
}
