import Defaults
import SwiftUI

/// Settings of the AI tab: the connection to Claude Code, what may interrupt the
/// user, what was asked and answered, saved rules, and the `brow` command.
struct AISettingsView: View {
    @ObservedObject private var bridge = ClaudeCodeBridge.shared
    @ObservedObject private var store = ClaudeCodeStore.shared

    @State private var installState: ClaudeCodeHookInstaller.InstallationState = .notInstalled
    @State private var hookError: String?
    @Default(.aiSoundEffectsEnabled) private var soundEffectsEnabled
    @Default(.aiFinishedStyle) private var finishedStyle
    @Default(.aiLimitWarnings) private var limitWarnings
    @State private var showsLimits = false
    @State private var limitsError: String?

    var body: some View {
        Form {
            hooksSection
            limitsSection
            preferencesSection
            rulesSection
            requestsSection
            commandSection
            bridgeSection
            lastEventSection
        }
        .formStyle(.grouped)
        .onAppear { refreshInstallState() }
    }

    // MARK: - Preferences

    @ViewBuilder
    private var preferencesSection: some View {
        Section {
            Picker("When Claude finishes", selection: $finishedStyle) {
                Text("Show it in the closed island").tag(FinishedStyle.pill)
                Text("Open the panel").tag(FinishedStyle.panel)
                Text("Do nothing").tag(FinishedStyle.off)
            }
            Toggle("Play sound effects", isOn: $soundEffectsEnabled)
                .toggleStyle(.switch)
                .onChange(of: soundEffectsEnabled) { _, newValue in
                    // Preview the chosen sound so the user hears what
                    // they're opting into — only when turning on.
                    if newValue { AISoundEffects.play(.notification) }
                }
        } header: {
            Text("Notifications")
        } footer: {
            Text("A request opens the panel on the display you are using. Nothing is announced for a session whose terminal tab is in front; Brow can tell this for iTerm2, Terminal, and tmux inside them. Sounds play when Claude asks for something or finishes, and when you jump to a session.")
        }
    }

    // MARK: - Bridge

    @ViewBuilder
    private var bridgeSection: some View {
        Section {
            HStack {
                Image(systemName: bridge.isListening ? "circle.fill" : "circle")
                    .foregroundStyle(bridge.isListening ? .green : .secondary)
                Text(bridge.isListening
                     ? "Listening on 127.0.0.1:\(ClaudeCodeBridge.port)"
                     : "Bridge not running")
                    .font(.body.monospaced())
            }
            if let error = bridge.lastError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            HStack {
                Button(bridge.isListening ? "Stop" : "Start") {
                    if bridge.isListening { bridge.stop() } else { bridge.start() }
                }
                Spacer()
                Text("Events received: \(bridge.totalEventsSeen)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Local connection")
        } footer: {
            Text("Claude Code hooks and the brow command report to Brow on this port. Only programs on this Mac can reach it, and requests from web pages are refused.")
        }
    }

    // MARK: - Hook installation

    @ViewBuilder
    private var hooksSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: installStateIcon)
                    .foregroundStyle(installStateTint)
                Text(installStateTitle)
                    .font(.body.weight(.medium))
                Spacer()
            }

            if case .installedWithSiblings(let siblings) = installState {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Other tools have hooks for the same events. Claude Code runs them next to Brow's:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(siblings, id: \.self) { command in
                        Text(command)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
            }

            if installState == .outdated {
                Text("This version of Brow uses more of Claude Code's events: what it is doing, its agents and task list, errors and interruptions. Update the hooks to see them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let error = hookError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            HStack {
                Button(installButtonLabel) {
                    do {
                        try ClaudeCodeHookInstaller.install()
                        hookError = nil
                    } catch {
                        hookError = error.localizedDescription
                    }
                    refreshInstallState()
                }
                .buttonStyle(.borderedProminent)

                Button("Uninstall") {
                    do {
                        try ClaudeCodeHookInstaller.uninstall()
                        hookError = nil
                    } catch {
                        hookError = error.localizedDescription
                    }
                    refreshInstallState()
                }
                .disabled(!isInstalled)

                Spacer()

                Button("Refresh") { refreshInstallState() }
            }

            DisclosureGroup("Details") {
                LabeledContent("Claude settings") {
                    Text(ClaudeCodeHookInstaller.claudeSettingsPath)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                LabeledContent("Hook command") {
                    Text(ClaudeCodeHookInstaller.currentHookCommand)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
            }
        } header: {
            Text("Claude Code hooks")
        } footer: {
            Text("Adds Brow's entries to the hooks in \(ClaudeCodeHookInstaller.claudeSettingsPath). Uninstall removes only what Brow added. Sessions started afterwards use them.")
        }
    }

    private var installStateIcon: String {
        switch installState {
        case .installed:                return "checkmark.seal.fill"
        case .installedWithSiblings:    return "checkmark.seal"
        case .outdated:                 return "arrow.triangle.2.circlepath"
        case .notInstalled:             return "circle"
        }
    }

    private var installStateTint: Color {
        switch installState {
        case .installed:                return .green
        case .installedWithSiblings:    return .green
        case .outdated:                 return .orange
        case .notInstalled:             return .secondary
        }
    }

    private var installStateTitle: String {
        switch installState {
        case .installed:                return "Hooks installed"
        case .installedWithSiblings:    return "Hooks installed, next to others"
        case .outdated:                 return "Hooks need an update"
        case .notInstalled:             return "Hooks not installed"
        }
    }

    private var installButtonLabel: String {
        switch installState {
        case .notInstalled:             return "Install Hooks"
        case .outdated:                 return "Update Hooks"
        default:                        return "Reinstall"
        }
    }

    private var isInstalled: Bool {
        switch installState {
        case .installed, .installedWithSiblings, .outdated: return true
        case .notInstalled: return false
        }
    }

    private func refreshInstallState() {
        installState = ClaudeCodeHookInstaller.currentState()
        showsLimits = StatusLineTap.isOn
    }

    // MARK: - Usage limits

    @ViewBuilder
    private var limitsSection: some View {
        Section {
            Toggle("Show how much of your Claude limits is used", isOn: Binding(get: { showsLimits }, set: setShowsLimits))
            if showsLimits {
                Toggle("Tell me at 80% and 95%", isOn: $limitWarnings)
            }
            if let limitsError {
                Text(limitsError).font(.callout).foregroundStyle(.red)
            }
        } header: {
            Text("Usage limits")
        } footer: {
            Text("For Claude subscriptions. Claude Code tells the 5-hour and weekly limits to its status line only, so Brow puts itself in front of the status line command in \(ClaudeCodeHookInstaller.claudeSettingsPath). Your status line looks the same as before, and turning this off puts your command back. The numbers appear after Claude's next answer.")
        }
        .toggleStyle(.switch)
    }

    private func setShowsLimits(_ isOn: Bool) {
        do {
            if isOn {
                try StatusLineTap.turnOn()
            } else {
                try StatusLineTap.turnOff()
                AIAppModel.shared.usage = UsageLimits()
                Defaults[.aiUsageLimits] = []
            }
            limitsError = nil
        } catch {
            limitsError = error.localizedDescription
        }
        refreshInstallState()
    }

    // MARK: - Requests

    @ViewBuilder
    private var requestsSection: some View {
        Section {
            if store.recentlyResolved.isEmpty {
                Text("Nothing was asked yet.").foregroundStyle(.secondary)
            }
            ForEach(store.recentlyResolved) { resolved in
                resolvedRow(resolved)
            }
            if !store.recentlyResolved.isEmpty {
                Button("Clear") { store.clearRecentlyResolved() }.controlSize(.small)
            }
        } header: {
            Text("Recent requests")
        } footer: {
            Text("What Claude asked for and how it was answered, since Brow started.")
        }
    }

    @ViewBuilder
    private func resolvedRow(_ resolved: ResolvedApproval) -> some View {
        let a = resolved.approval
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(resolved.statusTint).frame(width: 6, height: 6)
            Text(a.toolName)
                .font(.callout.weight(.medium))
            Text(a.targetDescription)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(resolved.statusLabel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(resolved.statusTint)
            Text(resolved.resolvedAt, style: .relative)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Saved "Always allow" rules

    @ViewBuilder
    private var rulesSection: some View {
        Section {
            if !blanketTools.isEmpty {
                Label {
                    Text("Brow allows every use of \(blanketTools.formatted()) without asking, in all projects. Remove a rule to be asked again.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.callout)
            }
            if store.rules.isEmpty {
                Text("No saved \"always allow\" rules.")
                    .foregroundStyle(.secondary)
            } else {
                DisclosureGroup("\(store.rules.count) rules") {
                    ForEach(store.rules) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(rule.toolName)
                                    .font(.body.monospaced())
                                Text(rule.argMatcher ?? "(any arguments)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(rule.decision.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(rule.decision == .allow ? .green : .red)
                            Button("Remove", role: .destructive) {
                                store.removeRule(rule)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            if let err = store.lastRuleError {
                Text(err).font(.callout).foregroundStyle(.red)
            }
        } header: {
            Text("Saved rules")
        } footer: {
            Text("Kept in \(PermissionRule.rulesPath) by earlier versions. What you allow from the panel now becomes one of Claude Code's own rules, limited to what its button says.")
        }
    }

    /// Tools that can do the most harm, allowed whatever their input is.
    private var blanketTools: [String] {
        ["Bash", "Edit", "MultiEdit", "Write", "WebFetch"].filter { tool in
            store.rules.contains { $0.toolName == tool && $0.decision == .allow && $0.argMatcher == nil }
        }
    }

    // MARK: - brow command

    @ViewBuilder
    private var commandSection: some View {
        Section {
            LabeledContent("Command") {
                Text(ManagedHookBinary.commandURL.path)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(verbatim: "brow run -- npm test\nbrow show deploy \"Deploying\" --progress 40\nbrow done deploy")
                .font(.caption.monospaced())
                .textSelection(.enabled)
        } header: {
            Text("Show other work in the island")
        } footer: {
            Text("Any script can show its progress and result next to your sessions. The command is there once the hooks are installed. Add its folder to your PATH, or link it into a folder that is.")
        }
    }

    // MARK: - Last event echo

    @ViewBuilder
    private var lastEventSection: some View {
        Section {
            if let last = bridge.lastEvent {
                LabeledContent("Hook") {
                    Text(last.hookName).font(.body.monospaced())
                }
                LabeledContent("Received") {
                    Text(last.receivedAt.formatted(date: .omitted, time: .standard))
                        .font(.body.monospaced())
                }
                DisclosureGroup("Raw JSON") {
                    ScrollView(.vertical, showsIndicators: true) {
                        Text(last.rawJSON)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .frame(maxHeight: 220)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(.black.opacity(0.5))
                    )
                }
            } else {
                Text("No events received yet.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Last event")
        }
    }
}

#Preview {
    AISettingsView()
        .frame(width: 520, height: 640)
}
