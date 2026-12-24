import Darwin
import Foundation

/// Tells whether an agent has started a shell command.
///
/// Claude Code says nothing when a request is answered in the terminal, only when
/// the tool is done. Without this a server or a long test run would look like it
/// still waits for permission.
enum CommandProbe {
    static func isRunning(_ command: String, startedBy agent: pid_t, since: Date) -> Bool {
        children(of: agent).contains { pid in
            guard let started = startTime(of: pid), started >= since else { return false }
            return matches(commandLine: commandLine(of: pid), command: command)
        }
    }

    /// Claude Code runs `zsh -c "… eval '<command>' …"`. Only letters and digits
    /// are compared, because the command is quoted once more in there.
    static func matches(commandLine: String, command: String) -> Bool {
        let wanted = plain(command)
        return !wanted.isEmpty && plain(commandLine).contains("eval" + wanted)
    }

    private static func plain(_ text: String) -> String { text.filter { $0.isLetter || $0.isNumber } }

    private static func children(of pid: pid_t) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 512)
        let bytes = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return Array(pids.prefix(max(0, Int(bytes)) / MemoryLayout<pid_t>.stride)).filter { $0 > 0 }
    }

    private static func startTime(of pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
    }

    private static func commandLine(of pid: pid_t) -> String {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &buffer, &size, nil, 0) == 0 else { return "" }
        return String(decoding: buffer.prefix(size), as: UTF8.self)
    }
}
