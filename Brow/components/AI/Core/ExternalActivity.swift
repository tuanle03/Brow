import Foundation

/// Something another program shows in the island through `POST /activity`, which
/// is what the `brow` command line tool uses. Display only.
struct ExternalActivity: Identifiable, Equatable, Sendable {
    enum State: String, Decodable, Sendable { case running, done, failed }

    let id: String
    var title: String
    var detail: String?
    /// 0…1
    var progress: Double?
    var icon: String?
    var url: URL?
    var state: State
    var startedAt: Date
    var updatedAt: Date
}

/// The wire format. Fields left out keep their value, `cleared` removes the activity.
struct ActivityUpdate: Decodable, Equatable {
    enum State: String, Decodable { case running, done, failed, cleared }

    var id: String
    var title: String?
    var detail: String?
    var progress: Double?
    var icon: String?
    var url: String?
    var state: State?
}

struct ActivityList: Equatable, Sendable {
    /// Newest first.
    private(set) var items: [ExternalActivity] = []

    static let limit = 20
    /// A program that crashed never reports the end.
    static let silence: TimeInterval = 30 * 60
    static let keepFinished: TimeInterval = 10 * 60

    var running: [ExternalActivity] { items.filter { $0.state == .running } }

    /// Returns the activity if this update finished it, and false for an update
    /// that says too little to show.
    enum Outcome: Equatable { case updated, finished(ExternalActivity), refused }

    mutating func apply(_ update: ActivityUpdate, now: Date) -> Outcome {
        prune(now: now)
        let id = Self.clean(update.id, limit: 100)
        guard let id else { return .refused }
        if update.state == .cleared {
            items.removeAll { $0.id == id }
            return .updated
        }
        let old = items.first { $0.id == id }
        guard let title = Self.clean(update.title, limit: 200) ?? old?.title else { return .refused }
        let state = ExternalActivity.State(rawValue: (update.state ?? .running).rawValue) ?? .running
        let restarts = old?.state != .running && state == .running
        let activity = ExternalActivity(
            id: id,
            title: title,
            detail: Self.clean(update.detail, limit: 300) ?? old?.detail,
            progress: state == .running ? update.progress.map { min(max($0, 0), 1) } ?? old?.progress : nil,
            icon: Self.clean(update.icon, limit: 60) ?? old?.icon,
            url: update.url.flatMap(Self.webURL) ?? old?.url,
            state: state,
            startedAt: restarts ? now : old?.startedAt ?? now,
            updatedAt: now
        )
        items.removeAll { $0.id == id }
        items.insert(activity, at: 0)
        items = Array(items.prefix(Self.limit))
        return state != .running && old?.state != state ? .finished(activity) : .updated
    }

    mutating func prune(now: Date) {
        items.removeAll {
            now.timeIntervalSince($0.updatedAt) > ($0.state == .running ? Self.silence : Self.keepFinished)
        }
    }

    mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    private static func clean(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let line = text.prefix(limit).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : line
    }

    /// Anything else, such as `file:` or an app's own scheme, could do more than
    /// open a page when it is clicked.
    private static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else {
            return nil
        }
        return url
    }
}
