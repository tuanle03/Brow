import Foundation

/// Finds which terminal is showing a tmux pane, and makes tmux show it.
///
/// Resolved at click time rather than in the hook: panes move between windows
/// and sessions get attached elsewhere long after the agent started.
struct TmuxLocator: Sendable {
    enum Location: Equatable {
        /// The pane is now visible in the terminal that owns this tty.
        case attached(clientTTY: String, clientPID: pid_t)
        /// The pane exists but no terminal is attached to its session.
        case detached
        /// The pane or its server is gone.
        case missing
    }

    private let binary: String
    private let socket: String
    /// Runs tmux with the given arguments; `nil` when it fails.
    private let run: @Sendable ([String]) -> String?

    /// `nil` when tmux is not installed or the socket is not this user's.
    init?(socket: String) {
        guard let binary = Self.installedBinary, Self.isOwnedByCurrentUser(socket) else { return nil }
        self.init(binary: binary, socket: socket) { Self.launch(binary, ["-S", socket] + $0) }
    }

    init(binary: String, socket: String, run: @escaping @Sendable ([String]) -> String?) {
        self.binary = binary
        self.socket = socket
        self.run = run
    }

    /// Selects the pane and reports where it can be seen. With several
    /// terminals attached, the most recently used one wins.
    func reveal(pane: String) -> Location {
        // A window can be linked into several sessions, so one pane may have
        // several homes.
        let homes = rows(["list-panes", "-a", "-F", "#{pane_id} #{session_id} #{window_id}"])
            .filter { $0.count == 3 && $0[0] == pane }
        guard let home = homes.first else { return .missing }

        let client = rows(["list-clients", "-F", "#{client_tty} #{client_pid} #{client_activity} #{session_id}"])
            .filter { client in client.count == 4 && homes.contains { $0[1] == client[3] } }
            .max { (Int($0[2]) ?? 0) < (Int($1[2]) ?? 0) }

        _ = run(["select-window", "-t", "\(client?[3] ?? home[1]):\(home[2])"])
        _ = run(["select-pane", "-t", pane])

        guard let client, let pid = pid_t(client[1]) else { return .detached }
        return .attached(clientTTY: client[0], clientPID: pid)
    }

    /// The terminals that show the pane at this moment, by tty. Changes nothing.
    func terminalsShowing(pane: String) -> [String] {
        let homes = rows(["list-panes", "-a", "-F", "#{pane_id} #{session_id} #{window_active} #{window_zoomed_flag} #{pane_active}"])
            .filter { $0.count == 5 && $0[0] == pane && $0[2] == "1" && ($0[3] == "0" || $0[4] == "1") }
        guard !homes.isEmpty else { return [] }
        return rows(["list-clients", "-F", "#{client_tty} #{session_id}"])
            .filter { client in client.count == 2 && homes.contains { $0[1] == client[1] } }
            .map { $0[0] }
    }

    func tty(of pane: String) -> String? {
        rows(["list-panes", "-a", "-F", "#{pane_id} #{pane_tty}"]).first { $0.count == 2 && $0[0] == pane }?[1]
    }

    /// Types `text` into the pane, literally. Returns whether tmux took it.
    func type(_ text: String, into pane: String) -> Bool {
        // While the user has scrolled up, keys go to tmux instead of the program.
        if let mode = rows(["display-message", "-p", "-t", pane, "#{pane_in_mode}"]).first?.first, mode != "0" {
            _ = run(["send-keys", "-t", pane, "-X", "cancel"])
        }
        return run(["send-keys", "-t", pane, "-l", "--", Self.literal(text)]) != nil
    }

    /// tmux takes a semicolon at the end of an argument for the end of the command.
    static func literal(_ text: String) -> String {
        text.hasSuffix(";") ? text.dropLast() + "\\;" : text
    }

    func pressReturn(in pane: String) -> Bool {
        run(["send-keys", "-t", pane, "Enter"]) != nil
    }

    /// Command line that shows the pane in a fresh terminal. `-u` because a
    /// terminal started this way may not have a UTF-8 locale set.
    func attachCommand(pane: String) -> String {
        "\(binary) -u -S \(socket) attach-session -t \(pane)"
    }

    private func rows(_ arguments: [String]) -> [[String]] {
        (run(arguments) ?? "").split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
    }

    // MARK: - System access

    /// A GUI app does not inherit the shell's `PATH`, and a path taken from the
    /// hook would let any local process choose what Brow executes.
    private static let installedBinary: String? = [
        "/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux",
        "/run/current-system/sw/bin/tmux", "/usr/bin/tmux",
    ].first(where: FileManager.default.isExecutableFile)

    private static func isOwnedByCurrentUser(_ path: String) -> Bool {
        let owner = try? FileManager.default.attributesOfItem(atPath: path)[.ownerAccountID] as? NSNumber
        return owner?.uint32Value == getuid()
    }

    private static func launch(_ binary: String, _ arguments: [String]) -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // A wedged tmux server would otherwise hang the click forever.
        let watchdog = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: watchdog)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
