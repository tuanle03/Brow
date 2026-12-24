import Foundation

/// Claude Code tells the limits of the account to one place only: the user's status
/// line command. Brow puts itself in front of that command and gets a copy of its
/// input. The command itself runs as before, whether Brow is there or not.
enum StatusLineTap {
    enum TapError: LocalizedError {
        case unknownStatusLine

        var errorDescription: String? {
            "The status line in \(ClaudeCodeHookInstaller.claudeSettingsPath) is of a kind Brow doesn't know, so it was left alone."
        }
    }

    // Claude Code runs this with `/bin/sh -c`. The part for Brow is in the background
    // and prints nothing, so the status line neither waits for it nor changes.
    private static let start = #"brow_in=$(cat); printf %s "$brow_in" | '"#
    private static let middle = #"' --limits >/dev/null 2>&1 & printf %s "$brow_in" | ("# + "\n"
    /// On a line of its own: the user's command may end in a comment.
    private static let end = "\n)"
    /// Stands in for a command, because empty parentheses are an error.
    private static let nothing = ":"

    static func command(around original: String, binaryPath: String) -> String {
        start + binaryPath + middle + (original.isEmpty ? nothing : original) + end
    }

    /// The user's own command, empty if there was none. Nil if Brow is not in `command`.
    static func original(in command: String) -> String? {
        guard command.hasPrefix(start), command.hasSuffix(end),
              let middle = command.range(of: middle), middle.upperBound <= command.index(command.endIndex, offsetBy: -end.count)
        else { return nil }
        let original = String(command[middle.upperBound...].dropLast(end.count))
        return original == nothing ? "" : original
    }

    // MARK: - Settings file

    static var isOn: Bool {
        (try? ClaudeCodeHookInstaller.loadSettings()).map(isAttached(to:)) ?? false
    }

    static func turnOn() throws {
        let binaryPath = try ManagedHookBinary.ensureInstalled().path
        try ClaudeCodeHookInstaller.mutateSettings { try attach(to: &$0, binaryPath: binaryPath) }
    }

    static func turnOff() throws {
        try ClaudeCodeHookInstaller.mutateSettings { detach(from: &$0) }
    }

    typealias Settings = ClaudeCodeHookInstaller.Settings

    static func isAttached(to settings: Settings) -> Bool {
        command(in: settings).flatMap(original(in:)) != nil
    }

    static func attach(to settings: inout Settings, binaryPath: String) throws {
        detach(from: &settings)
        var statusLine: Settings = ["type": "command"]
        if let existing = settings["statusLine"] {
            guard let existing = existing as? Settings, existing["command"] is String else { throw TapError.unknownStatusLine }
            statusLine = existing
        }
        statusLine["command"] = command(around: statusLine["command"] as? String ?? "", binaryPath: binaryPath)
        settings["statusLine"] = statusLine
    }

    static func detach(from settings: inout Settings) {
        guard var statusLine = settings["statusLine"] as? Settings,
              let original = command(in: settings).flatMap(original(in:)) else { return }
        statusLine["command"] = original
        settings["statusLine"] = original.isEmpty ? nil : statusLine
    }

    private static func command(in settings: Settings) -> String? {
        (settings["statusLine"] as? Settings)?["command"] as? String
    }
}
