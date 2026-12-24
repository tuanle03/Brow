import Foundation

/// Owns the on-disk side of the Claude Code integration:
///
/// 1. Copies the `BrowAgentHook` program to a stable place. Claude Code runs it for
///    each hook event; it forwards the event to `ClaudeCodeBridge` over loopback
///    and prints the response.
/// 2. Reads, mutates, and rewrites `~/.claude/settings.json` so Claude Code
///    knows to call that script. We append our hook entry rather than
///    overwriting, so existing user hooks (Masko's, custom scripts) keep
///    working. Uninstall removes only the entries whose `command` matches
///    the installed script path, again leaving everything else untouched.
///
/// All file IO is synchronous and runs off MainActor so the UI can call
/// install / uninstall from a Button action.
enum ClaudeCodeHookInstaller {

    /// One hook event Brow subscribes to.
    struct Subscription: Equatable {
        let event: String
        /// Runs beside the agent instead of holding it up. Only for reports whose
        /// order against the next event does not matter.
        var async = false
        /// Seconds until Claude Code gives up on the hook. Its default is ten
        /// minutes, too short for a request that waits for someone at lunch.
        var timeout: Int?
    }

    static let subscriptions: [Subscription] = [
        Subscription(event: "SessionStart"),
        Subscription(event: "SessionEnd"),
        Subscription(event: "UserPromptSubmit"),
        Subscription(event: "PermissionRequest", timeout: 86_400),
        Subscription(event: "Notification", async: true),
        Subscription(event: "PreToolUse", async: true),
        Subscription(event: "PostToolUse", async: true),
        Subscription(event: "PostToolUseFailure", async: true),
        Subscription(event: "SubagentStart", async: true),
        Subscription(event: "SubagentStop", async: true),
        Subscription(event: "Stop"),
        Subscription(event: "StopFailure"),
        Subscription(event: "Interrupt"),
    ]

    enum InstallationState: Equatable {
        case notInstalled
        case installed
        /// Settings.json references our hook AND another tool's hook command
        /// at the same hook. Not strictly a conflict — Claude Code runs all
        /// matching hooks in parallel — but surface it so the user knows
        /// they might see double prompts.
        case installedWithSiblings(siblingCommands: [String])
        /// Written by an earlier version: some events or options are missing.
        case outdated
    }

    enum InstallError: LocalizedError {
        case homeDirectoryUnavailable
        case scriptWriteFailed(underlying: Error)
        case settingsReadFailed(underlying: Error)
        case settingsParseFailed(reason: String)
        case settingsWriteFailed(underlying: Error)

        var errorDescription: String? {
            switch self {
            case .homeDirectoryUnavailable:
                return "Could not resolve the user's home directory."
            case .scriptWriteFailed(let e):
                return "Couldn't write the hook script: \(e.localizedDescription)"
            case .settingsReadFailed(let e):
                return "Couldn't read ~/.claude/settings.json: \(e.localizedDescription)"
            case .settingsParseFailed(let reason):
                return "~/.claude/settings.json is not valid JSON: \(reason)"
            case .settingsWriteFailed(let e):
                return "Couldn't write ~/.claude/settings.json: \(e.localizedDescription)"
            }
        }
    }

    // MARK: - Paths

    /// Real user home — `NSHomeDirectory()` returns the sandbox container
    /// when Brow runs sandboxed, and Claude Code only reads the *actual*
    /// `~/.claude/settings.json`. `getpwuid` is not redirected by the
    /// sandbox so it gives us the host home path.
    static var realHomeDirectory: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return String(cString: dir)
        }
        return NSHomeDirectory()
    }

    /// Legacy path of the standalone hook script Brow used to write before
    /// switching to an inline `curl` command. Kept so uninstall can clean
    /// up the file written by older builds.
    static var hookScriptPath: String {
        (realHomeDirectory as NSString).appendingPathComponent(".brow/hooks/brow-claude-hook")
    }

    /// Legacy inline `curl` command Brow wrote before switching to the
    /// managed `BrowAgentHook` binary. Fixed literal — never parameterized.
    /// Kept only so `isOurCommand` still recognizes (and `install`/`uninstall`
    /// still sweep away) the entry every pre-upgrade Brow install already has
    /// in `~/.claude/settings.json`; without it, upgrading would append the
    /// new binary command alongside the old curl command instead of
    /// replacing it, double-firing every hook event.
    static let legacyCurlCommand: String =
        "curl --silent --max-time 60 -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:21064/event"

    static var claudeSettingsPath: String {
        (realHomeDirectory as NSString).appendingPathComponent(".claude/settings.json")
    }

    /// Command Claude Code runs for each covered hook event: the managed
    /// `BrowAgentHook` binary (Task 0.2), which reads the hook payload from
    /// stdin, POSTs it to the local bridge, and prints the response back to
    /// stdout. Pure and testable — no filesystem access.
    static func hookCommand(binaryPath: String) -> String {
        "'\(binaryPath)' --source claude"
    }

    /// The hook command currently referenced in settings.json, based on the
    /// managed install path. Used for detection (`isOurCommand`) — doesn't
    /// require the binary to actually be installed. Also shown verbatim in
    /// the Settings → AI "Details" disclosure.
    static var currentHookCommand: String {
        hookCommand(binaryPath: ManagedHookBinary.installedURL.path)
    }

    // MARK: - Public API

    static func install() throws {
        let binaryPath = try ManagedHookBinary.ensureInstalled().path
        try mutateSettings { settings in
            attachOurHook(to: &settings, binaryPath: binaryPath)
        }
        removeLegacyHookScript()
    }

    static func uninstall() throws {
        try mutateSettings { settings in
            detachOurHook(from: &settings)
            StatusLineTap.detach(from: &settings)
        }
        removeLegacyHookScript()
    }

    static func currentState() -> InstallationState {
        let settings = (try? loadSettings()) ?? [:]
        let referenced = settingsReferenceOurHook(settings)
        if !referenced { return .notInstalled }
        if !isUpToDate(settings) { return .outdated }
        let siblings = siblingCommandsAlongsideOurs(in: settings)
        return siblings.isEmpty ? .installed : .installedWithSiblings(siblingCommands: siblings)
    }

    /// Best-effort cleanup of the on-disk hook script written by Brow
    /// builds prior to the inline-command switch. Quarantined or not, the
    /// file is no longer referenced from settings.json once `install` has
    /// run, so deleting it just keeps `~/.brow/hooks/` tidy. Failures are
    /// silent — leftover orphan is harmless.
    private static func removeLegacyHookScript() {
        try? FileManager.default.removeItem(atPath: hookScriptPath)
    }

    // MARK: - settings.json mutations

    typealias Settings = [String: Any]

    static func mutateSettings(_ change: (inout Settings) throws -> Void) throws {
        var settings = try loadSettings()
        try change(&settings)
        try writeSettings(settings)
    }

    static func loadSettings() throws -> Settings {
        let path = claudeSettingsPath
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return [:] }
        let url = URL(fileURLWithPath: path)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw InstallError.settingsReadFailed(underlying: error)
        }
        if data.isEmpty { return [:] }
        do {
            let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            guard let dict = object as? [String: Any] else {
                throw InstallError.settingsParseFailed(reason: "Top-level value is not an object.")
            }
            return dict
        } catch let error as InstallError {
            throw error
        } catch {
            throw InstallError.settingsParseFailed(reason: error.localizedDescription)
        }
    }

    private static func writeSettings(_ settings: Settings) throws {
        let url = URL(fileURLWithPath: claudeSettingsPath)
        let parent = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        do {
            let data = try JSONSerialization.data(
                withJSONObject: settings,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            try data.write(to: url, options: [.atomic])
        } catch {
            throw InstallError.settingsWriteFailed(underlying: error)
        }
    }

    /// Adds our hook entry under each covered hook name. Existing entries at
    /// the same hook key are preserved. Also sweeps legacy hook keys (e.g.
    /// the old PreToolUse entry) so we never leave a stale Brow reference
    /// behind after a hook-event migration.
    static func attachOurHook(to settings: inout Settings, binaryPath: String) {
        var hooks = (settings["hooks"] as? Settings) ?? [:]

        // 1. Strip any existing Brow reference, anywhere in the hooks dict.
        sweepOurHook(from: &hooks)

        // 2. Re-attach under the currently-covered hook names.
        for subscription in subscriptions {
            var bucket = (hooks[subscription.event] as? [Any]) ?? []
            bucket.append(["matcher": "*", "hooks": [entry(for: subscription, binaryPath: binaryPath)]] as [String: Any])
            hooks[subscription.event] = bucket
        }
        settings["hooks"] = hooks
    }

    private static func entry(for subscription: Subscription, binaryPath: String) -> [String: Any] {
        var entry: [String: Any] = ["type": "command", "command": hookCommand(binaryPath: binaryPath)]
        if subscription.async { entry["async"] = true }
        if let timeout = subscription.timeout { entry["timeout"] = timeout }
        return entry
    }

    /// Whether every subscription is there the way this version writes it.
    static func isUpToDate(_ settings: Settings) -> Bool {
        let hooks = settings["hooks"] as? Settings ?? [:]
        return subscriptions.allSatisfy { subscription in
            (hooks[subscription.event] as? [[String: Any]] ?? [])
                .flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
                .contains {
                    $0["command"] as? String == currentHookCommand
                        && ($0["async"] as? Bool ?? false) == subscription.async
                        && $0["timeout"] as? Int == subscription.timeout
                }
        }
    }

    /// Identifies a hook entry as Brow's own — the managed-binary command,
    /// the legacy inline-curl command (pre-Task-0.4 installs), or the
    /// legacy on-disk script path (pre-curl installs).
    static func isOurCommand(_ command: String) -> Bool {
        command == currentHookCommand || command == legacyCurlCommand || command == hookScriptPath
    }

    /// Removes only the hook entries whose nested `command` field matches
    /// our installed script path. Leaves everything else alone.
    private static func detachOurHook(from settings: inout Settings) {
        guard var hooks = settings["hooks"] as? Settings else { return }
        sweepOurHook(from: &hooks)
        if hooks.isEmpty {
            settings.removeValue(forKey: "hooks")
        } else {
            settings["hooks"] = hooks
        }
    }

    /// Removes every command that matches Brow's inline command or the legacy
    /// script path, across all hook event keys. A command of the user's in the same
    /// entry stays. Empty entries and buckets get pruned. Mutates in place.
    private static func sweepOurHook(from hooks: inout Settings) {
        for hookName in Array(hooks.keys) {
            guard var bucket = hooks[hookName] as? [Any] else { continue }
            bucket = bucket.compactMap { entry in
                guard var dict = entry as? [String: Any],
                      let inner = dict["hooks"] as? [[String: Any]] else { return entry }
                let others = inner.filter { !isOurCommand(($0["command"] as? String) ?? "") }
                guard others.count < inner.count else { return entry }
                dict["hooks"] = others
                return others.isEmpty ? nil : dict
            }
            if bucket.isEmpty {
                hooks.removeValue(forKey: hookName)
            } else {
                hooks[hookName] = bucket
            }
        }
    }

    private static func settingsReferenceOurHook(_ settings: Settings) -> Bool {
        guard let hooks = settings["hooks"] as? Settings else { return false }
        for hookName in subscriptions.map(\.event) {
            guard let bucket = hooks[hookName] as? [Any] else { continue }
            for entry in bucket {
                guard let dict = entry as? [String: Any],
                      let inner = dict["hooks"] as? [[String: Any]] else { continue }
                if inner.contains(where: { isOurCommand(($0["command"] as? String) ?? "") }) {
                    return true
                }
            }
        }
        return false
    }

    /// Returns command paths of any *other* PermissionRequest / Notification
    /// hooks the user already has, so the Settings panel can surface "Masko
    /// is also installed" / "an extra hook from <path> is active".
    private static func siblingCommandsAlongsideOurs(in settings: Settings) -> [String] {
        guard let hooks = settings["hooks"] as? Settings else { return [] }
        var siblings: Set<String> = []
        for hookName in subscriptions.map(\.event) {
            guard let bucket = hooks[hookName] as? [Any] else { continue }
            for entry in bucket {
                guard let dict = entry as? [String: Any],
                      let inner = dict["hooks"] as? [[String: Any]] else { continue }
                for hook in inner {
                    if let command = hook["command"] as? String, !isOurCommand(command) {
                        siblings.insert(command)
                    }
                }
            }
        }
        return siblings.sorted()
    }
}

/// Manages the on-disk copy of the `BrowAgentHook` CLI binary embedded in
/// the app (Task 0.2, `Contents/Helpers/BrowAgentHook`). Claude Code execs
/// hook commands from *outside* the app sandbox, so the binary must live at
/// a stable, real-home path rather than inside `Brow.app` — the app bundle
/// can move or be re-signed between launches, and a path inside it would
/// break the hook until the next `install()`.
enum ManagedHookBinary {
    enum InstallError: LocalizedError {
        case bundledBinaryMissing

        var errorDescription: String? {
            "BrowAgentHook is missing from the app bundle."
        }
    }

    static var installedURL: URL {
        URL(fileURLWithPath: ClaudeCodeHookInstaller.realHomeDirectory)
            .appendingPathComponent("Library/Application Support/Brow/bin/BrowAgentHook")
    }

    static var bundledURL: URL? {
        Bundle.main.url(forResource: "BrowAgentHook", withExtension: nil, subdirectory: "Helpers")
            ?? Bundle.main.executableURL?.deletingLastPathComponent()
                .appendingPathComponent("../Helpers/BrowAgentHook").standardizedFileURL
    }

    /// Copies the bundled binary to the managed path if missing or changed,
    /// then makes sure it's executable. Returns the managed path.
    @discardableResult
    static func ensureInstalled() throws -> URL {
        guard let bundled = bundledURL, FileManager.default.fileExists(atPath: bundled.path) else {
            throw InstallError.bundledBinaryMissing
        }
        let installed = installedURL
        let fm = FileManager.default
        try fm.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)

        let upToDate = fm.fileExists(atPath: installed.path)
            && (try? Data(contentsOf: bundled)) == (try? Data(contentsOf: installed))
        if upToDate {
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installed.path)
            linkCommand()
            return installed
        }
        // Rename over the old copy instead of delete + copy: a hook that fires
        // mid-update then runs either the old or the new binary, never a missing
        // or half-written one.
        let staged = installed.appendingPathExtension("new")
        try? fm.removeItem(at: staged)
        try fm.copyItem(at: bundled, to: staged)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        guard rename(staged.path, installed.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        linkCommand()
        return installed
    }

    /// The same program under the name people type, see `ActivityCommand`.
    static var commandURL: URL { installedURL.deletingLastPathComponent().appendingPathComponent("brow") }

    private static func linkCommand() {
        let fm = FileManager.default
        guard (try? fm.destinationOfSymbolicLink(atPath: commandURL.path)) != installedURL.lastPathComponent else { return }
        try? fm.removeItem(at: commandURL)
        try? fm.createSymbolicLink(atPath: commandURL.path, withDestinationPath: installedURL.lastPathComponent)
    }

    /// Brings an already-installed hook up to date after an app update. Does
    /// nothing if the user never installed the hook.
    static func refreshIfInstalled() {
        guard FileManager.default.fileExists(atPath: installedURL.path) else { return }
        do {
            try ensureInstalled()
        } catch {
            NSLog("ManagedHookBinary: refresh failed: \(error.localizedDescription)")
        }
    }
}
