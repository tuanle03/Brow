import SwiftUI

/// One line for each Claude account: how much of its limits is used and when they
/// reset.
struct UsageLimitsView: View {
    var accounts: [AccountUsage]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 7) {
            ForEach(accounts) { account in
                GridRow {
                    if accounts.count > 1 {
                        HugWidth(max: 72) { Text(account.name).fontWeight(.semibold) }
                            .foregroundStyle(V6Palette.paper)
                    }
                    UsageGauge(title: "5 hours", window: account.fiveHours)
                    UsageGauge(title: "Week", window: account.week)
                }
                .accessibilityElement(children: .combine)
                .help(account.reportedAt.map { "As of \($0.resetTime())" } ?? "")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(V6Palette.paper.opacity(0.6))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }
}

private struct UsageGauge: View {
    var title: LocalizedStringKey
    /// Nil once the window ended, until Claude Code reports the next one.
    var window: UsageWindow?

    private var tint: Color {
        switch window?.step ?? 0 {
        case 95...: IslandStatus.waitingForApproval
        case 80...: IslandStatus.waiting
        default: V6Palette.paper.opacity(0.55)
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Text(title)
            Capsule()
                .fill(V6Palette.paper.opacity(0.14))
                .overlay(alignment: .leading) {
                    Capsule().fill(tint).frame(width: 48 * min(max((window?.used ?? 0) / 100, 0), 1))
                }
                .clipShape(Capsule())
                .frame(width: 48, height: 5)
                .accessibilityHidden(true)
            if let window {
                Text(window.percent)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(window.step > 0 ? tint : V6Palette.paper.opacity(0.88))
                    .frame(width: 30, alignment: .leading)
                Text("resets \(window.resetsAt.resetTime())")
            } else {
                Text("has reset")
            }
        }
        .fixedSize()
    }
}

extension UsageWindow {
    /// Rounded down: 100% means that nothing is left.
    var percent: String { Self.percent(used) }

    static func percent(_ used: Double) -> String { "\(Int(used))%" }
}

extension UsageWarning {
    var title: String { String(localized: "\(UsageWindow.percent(used)) used") }

    var detail: String {
        switch window {
        case .fiveHours: String(localized: "of \(account.name)'s 5-hour limit, resets \(resetsAt.resetTime())")
        case .week: String(localized: "of \(account.name)'s weekly limit, resets \(resetsAt.resetTime())")
        }
    }
}

extension Date {
    /// The time, with the weekday unless it is within a day.
    func resetTime(now: Date = Date()) -> String {
        let time = Date.FormatStyle.dateTime.hour().minute()
        return formatted(abs(timeIntervalSince(now)) < 86_400 ? time : time.weekday(.abbreviated))
    }
}

#Preview {
    UsageLimitsView(accounts: [
        AccountUsage(id: "/x/home", fiveHours: UsageWindow(used: 12, resetsAt: .now.addingTimeInterval(9_000)),
                     week: UsageWindow(used: 31, resetsAt: .now.addingTimeInterval(300_000))),
        AccountUsage(id: "/x/work", fiveHours: UsageWindow(used: 96, resetsAt: .now.addingTimeInterval(3_000)),
                     week: UsageWindow(used: 82, resetsAt: .now.addingTimeInterval(200_000))),
    ])
    .frame(width: 602)
    .background(V6Palette.ink)
}
