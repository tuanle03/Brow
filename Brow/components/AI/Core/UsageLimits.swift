import Defaults
import Foundation

/// How much of a limit of a Claude plan is used up.
struct UsageWindow: Codable, Hashable, Sendable {
    /// Percent
    var used: Double
    var resetsAt: Date
    /// The last step of `UsageLimits.steps` the user was told about.
    var warnedAt: Double = 0

    var step: Double { UsageLimits.steps.last { used >= $0 } ?? 0 }
}

/// The limits of one Claude account.
struct AccountUsage: Codable, Hashable, Identifiable, Sendable, Defaults.Serializable {
    /// Claude Code's configuration folder, which is what tells accounts on one Mac
    /// apart. Empty for the standard one.
    let id: String
    var fiveHours: UsageWindow?
    var week: UsageWindow?
    /// When Claude Code last had something new to say.
    var reportedAt: Date?

    /// What people call the account: the part of the folder they chose.
    func name(home: String = NSHomeDirectory()) -> String {
        let path = id.hasPrefix(home) ? String(id.dropFirst(home.count)) : id
        for part in path.split(separator: "/").reversed() {
            var name = part.drop { $0 == "." }
            if name.hasPrefix("claude-") { name = name.dropFirst("claude-".count) }
            if !["", "claude", "config"].contains(name) { return String(name) }
        }
        return "Claude"
    }

    var name: String { name() }
}

/// What the status line of one session knows, see `HookPayload.limits`.
struct UsageReport: Decodable, Equatable {
    struct Window: Decodable, Equatable {
        var used: Double
        var resetsAt: Date

        enum CodingKeys: String, CodingKey { case used = "used_percentage", resetsAt = "resets_at" }

        init(used: Double, resetsAt: Date) {
            self.used = used
            self.resetsAt = resetsAt
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            used = try values.decode(Double.self, forKey: .used)
            resetsAt = Date(timeIntervalSince1970: try values.decode(Double.self, forKey: .resetsAt))
        }
    }

    var account: String?
    var session: String?
    /// How long the session has waited for answers. It grows with each one.
    var apiTime: Double?
    var fiveHours: Window?
    var week: Window?

    enum CodingKeys: String, CodingKey {
        case account, session, apiTime = "api_time", fiveHours = "five_hour", week = "seven_day"
    }
}

struct UsageWarning: Equatable {
    enum Window { case fiveHours, week }

    var account: AccountUsage
    var window: Window
    var used: Double
    var resetsAt: Date
}

struct UsageLimits: Equatable {
    /// Percent at which the user is told, once each.
    static let steps: [Double] = [80, 95]

    private(set) var accounts: [AccountUsage]
    private var apiTimes: [String: Double] = [:]

    init(accounts: [AccountUsage] = []) { self.accounts = accounts }

    /// Returns what the user should be told about.
    mutating func apply(_ report: UsageReport, now: Date) -> UsageWarning? {
        // Sessions report whenever their status line is drawn, with the numbers of
        // their last answer. Those of an idle session can be hours old.
        var isNews = false
        if let session = report.session, let time = report.apiTime {
            isNews = apiTimes[session].map { time > $0 } ?? false
            apiTimes[session] = time
        }
        let id = Self.id(of: report.account)
        let index = accounts.firstIndex { $0.id == id } ?? accounts.endIndex
        if index == accounts.endIndex { accounts.append(AccountUsage(id: id)) }
        let before = accounts[index]
        accounts[index].fiveHours = Self.merge(report.fiveHours, into: accounts[index].fiveHours, isNews: isNews, now: now)
        accounts[index].week = Self.merge(report.week, into: accounts[index].week, isNews: isNews, now: now)

        if isNews || accounts[index] != before { accounts[index].reportedAt = now }

        let account = accounts[index]
        let reached = [(UsageWarning.Window.fiveHours, account.fiveHours), (.week, account.week)]
            .compactMap { kind, window in window.map { (kind, $0) } }
            .filter { $0.1.step > $0.1.warnedAt }
            .max { $0.1.used < $1.1.used }
        for path in [\AccountUsage.fiveHours, \.week] {
            guard let window = accounts[index][keyPath: path] else { continue }
            accounts[index][keyPath: path]?.warnedAt = max(window.warnedAt, window.step)
        }
        return reached.map { UsageWarning(account: account, window: $0.0, used: $0.1.used, resetsAt: $0.1.resetsAt) }
    }

    /// The standard folder is the same account whether it was named or not.
    private static func id(of folder: String?) -> String {
        let path = ((folder ?? "") as NSString).standardizingPath
        return path == NSHomeDirectory() + "/.claude" ? "" : path
    }

    private static func merge(_ new: UsageReport.Window?, into old: UsageWindow?, isNews: Bool, now: Date) -> UsageWindow? {
        let old = old.flatMap { $0.resetsAt > now ? $0 : nil }
        guard let new, new.resetsAt > now else { return old }
        guard let old, new.resetsAt.timeIntervalSince(old.resetsAt) < 60 else {
            return UsageWindow(used: new.used, resetsAt: new.resetsAt)
        }
        guard isNews || (new.used > old.used && abs(new.resetsAt.timeIntervalSince(old.resetsAt)) < 60) else { return old }
        return UsageWindow(used: new.used, resetsAt: new.resetsAt, warnedAt: old.warnedAt)
    }

    /// What still holds, by name. A window that ended says nothing about the next.
    func current(at now: Date) -> [AccountUsage] {
        accounts.compactMap { account in
            var account = account
            if let window = account.fiveHours, window.resetsAt <= now { account.fiveHours = nil }
            if let window = account.week, window.resetsAt <= now { account.week = nil }
            return account.fiveHours == nil && account.week == nil ? nil : account
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
