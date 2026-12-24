import Foundation

/// How a session reads in the list, the cards and the closed island.
extension AgentSession {
    /// Reference's `AgentSession.staleCompletedDisplayThreshold` — how long
    /// a completed session sits before folding into the low-priority/idle
    /// presentation.
    static let staleCompletedThreshold: TimeInterval = 5 * 60

    /// Workspace name for headline display: the jump target's workspace
    /// name if present, else the tail piece of `title` after a "·"
    /// separator, else `title` itself. Ported from the reference's
    /// `spotlightWorkspaceName`.
    var spotlightWorkspaceName: String {
        if let workspace = jumpTarget?.workspaceName.trimmingCharacters(in: .whitespacesAndNewlines),
           !workspace.isEmpty {
            return workspace
        }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let pieces = trimmedTitle.split(separator: "·", maxSplits: 1).map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if pieces.count == 2, !pieces[1].isEmpty {
            return pieces[1]
        }

        return trimmedTitle
    }

    /// The session's opening prompt (its topic), falling back to the latest
    /// prompt if no initial one was recorded.
    private var openingPrompt: String? {
        let initial = claudeMetadata?.initialUserPrompt ?? codexMetadata?.initialUserPrompt
        return (initial?.isEmpty == false ? initial : nil) ?? latestUserPromptText
    }

    /// Row title: what the session is about, so that several sessions in one
    /// project can be told apart. The name the user gave it, else the one Claude
    /// Code gave it, else the opening prompt, else the project.
    var rowTitle: String {
        [claudeMetadata?.customTitle, claudeMetadata?.generatedTitle]
            .compactMap { $0 }.map(Self.oneLine).first { !$0.isEmpty }
            ?? openingPrompt.map(Self.promptLine).flatMap { $0.isEmpty ? nil : $0 }
            ?? spotlightWorkspaceName
    }

    /// The project, unless it already is the title.
    var rowProject: String? {
        let project = spotlightWorkspaceName
        return project.isEmpty || project == rowTitle ? nil : project
    }

    /// The most recent user prompt for this session (latest, else the
    /// opening one) — `nil` when neither is populated. Used for the row
    /// subtitle and expanded detail's "You: …" line.
    var latestUserPromptText: String? {
        let latest = claudeMetadata?.lastUserPrompt ?? codexMetadata?.lastUserPrompt
        let initial = claudeMetadata?.initialUserPrompt ?? codexMetadata?.initialUserPrompt
        return (latest?.isEmpty == false ? latest : nil) ?? (initial?.isEmpty == false ? initial : nil)
    }

    /// Where the session stands, next to the project: what is being asked for,
    /// what Claude does or answered, or the latest prompt. Never a repeat of the
    /// title, so it can be empty.
    var rowDetail: String {
        if phase.requiresAttention { return attentionText }
        if let failure, phase == .completed { return failure }
        if phase == .running, let progressText { return progressText }
        if phase != .running, let answer = claudeMetadata?.lastAssistantMessage.map(Self.plainLine), !answer.isEmpty {
            return answer
        }
        if let latest = latestUserPromptText.map(Self.promptLine), latest != rowTitle {
            return "You: \(latest.isEmpty ? "sent an image" : latest)"
        }
        return summary.hasPrefix("You: ") ? "" : summary
    }

    /// "3/7 Fix the bridge", or the current tool call when there is no task list.
    private var progressText: String? {
        // Once the turn is over only its agents still work.
        if work.turnEnded, !work.agents.isEmpty {
            return "Waiting for \(work.agents.count) agent\(work.agents.count == 1 ? "" : "s")"
        }
        let task = work.tasks.first { $0.status == .inProgress }?.subject
        let parts = [progressCount, (task ?? work.activity).map(Self.oneLine)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// "3/7", for as long as there is something left to do.
    var progressCount: String? {
        guard let progress = work.progress, progress.done < progress.total else { return nil }
        return "\(progress.done)/\(progress.total)"
    }

    /// How long the current turn has been going, or how long ago the session last
    /// moved: "<1m", "9m", "2h".
    func rowAge(now: Date) -> String {
        let since = phase == .running ? work.turnStartedAt ?? updatedAt : updatedAt
        let minutes = Int(now.timeIntervalSince(since)) / 60
        switch minutes {
        case ..<1: return phase == .running ? "<1m" : "now"
        case ..<60: return "\(minutes)m"
        case ..<1_440: return "\(minutes / 60)h"
        default: return "\(minutes / 1_440)d"
        }
    }

    /// "42s", "3m 5s", "1h 12m".
    static func shortDuration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        if total < 60 { return "\(total)s" }
        if total < 3_600 { return total % 60 == 0 ? "\(total / 60)m" : "\(total / 60)m \(total % 60)s" }
        return "\(total / 3_600)h \(total % 3_600 / 60)m"
    }

    /// Prompts are often multi-line; a `lineLimit(1)` label would show only the
    /// first line of one.
    private static func oneLine(_ text: String) -> String {
        text.prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A prompt without the markers that stand in for attachments. Empty when
    /// it was nothing but an image.
    private static func promptLine(_ prompt: String) -> String {
        oneLine(prompt.prefix(1_000).replacingOccurrences(
            of: #"\[Image[ :][^\]]*\]|</?pasted_content[^>]*>"#, with: " ", options: .regularExpression
        ))
    }

    /// The first line of a Markdown answer, without the markup.
    private static func plainLine(_ markdown: String) -> String {
        let line = markdown.split(whereSeparator: \.isNewline).lazy
            .map { $0.drop { $0.isWhitespace || "#>-".contains($0) } }
            .first { !$0.isEmpty && !$0.hasPrefix("```") && !$0.hasPrefix("|") }
        guard let line else { return "" }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let plain = (try? AttributedString(markdown: String(line), options: options)).map { String($0.characters) }
        return oneLine(plain ?? String(line))
    }

    /// v8 UI-only staleness: keeps `phase` unchanged, but lets callers fold
    /// older completed rows into a lower-priority/dimmed presentation.
    /// Pure — both `now` and `threshold` are caller-supplied. Ported from
    /// the reference's `isStaleCompletedForIsland(at:threshold:)`.
    func isStaleCompleted(now: Date, threshold: TimeInterval = AgentSession.staleCompletedThreshold) -> Bool {
        (phase == .completed || phase == .idle) && now.timeIntervalSince(updatedAt) >= threshold
    }

    /// What this session asks the user for, as the rest of a sentence that
    /// starts with the project name: "shop" + "wants to run git push".
    var attentionText: String {
        if phase == .waitingForAnswer {
            return questionPrompt.map { "asks: \(Self.oneLine($0.title))" } ?? "has a question"
        }
        guard let request = permissionRequest, let tool = request.toolName else { return "needs approval" }
        func input(_ key: String) -> String? {
            request.toolInput?[key].map { Self.oneLine($0.asDisplayString) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        let file = input("file_path").map { ($0 as NSString).lastPathComponent }
        switch tool {
        case "Bash": return "wants to run \(input("command") ?? "a command")"
        case "Edit", "MultiEdit": return "wants to edit \(file ?? "a file")"
        case "Write": return "wants to write \(file ?? "a file")"
        case "Read": return "wants to read \(file ?? "a file")"
        case "WebFetch": return "wants to open \(input("url") ?? "a page")"
        case "ExitPlanMode": return "has a plan to review"
        default: return "wants to use \(tool)"
        }
    }
}
