import SwiftUI

/// Something another program reports, see `ExternalActivity`. Laid out like a
/// session row, so that both read as one list.
struct ActivityRowView: View {
    var activity: ExternalActivity
    var now = Date()
    var onRemove: () -> Void

    @State private var isHovering = false

    private var tint: Color {
        switch activity.state {
        case .running: IslandStatus.running
        case .done: IslandStatus.completed
        case .failed: IslandStatus.waitingForApproval
        }
    }

    private var symbol: String {
        switch activity.state {
        case .running: activity.icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 } ?? "circle.fill"
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        }
    }

    private var age: String {
        let end = activity.state == .running ? now : activity.updatedAt
        return AgentSession.shortDuration(end.timeIntervalSince(activity.startedAt))
    }

    var body: some View {
        HStack(spacing: 10) {
            if let url = activity.url {
                Button { NSWorkspace.shared.open(url) } label: { content }
                    .buttonStyle(.plain)
                    .help(url.absoluteString)
            } else {
                content
            }
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isHovering ? 1 : 0)
            .help("Remove")
            .accessibilityLabel("Remove \(activity.title)")
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 16)
        .background(V6Palette.paper.opacity(isHovering ? 0.06 : 0))
        .onHover { isHovering = $0 }
    }

    private var content: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: symbol == "circle.fill" ? 8 : 11))
                .foregroundStyle(tint)
                .frame(width: 8)
                .accessibilityLabel(activity.state.rawValue)
            VStack(alignment: .leading, spacing: 2) {
                Text(activity.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V6Palette.paper)
                if let detail = activity.detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(V6Palette.paper.opacity(0.6))
                }
                if let progress = activity.progress {
                    ProgressView(value: progress).progressViewStyle(.linear).tint(tint).controlSize(.small)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Text(age)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(V6Palette.paper.opacity(0.6))
                .fixedSize()
        }
        .contentShape(Rectangle())
    }
}

#Preview {
    VStack(spacing: 0) {
        ActivityRowView(activity: ExternalActivity(
            id: "1", title: "Deploy to staging", detail: "Uploading assets", progress: 0.4, icon: "shippingbox",
            state: .running, startedAt: .now.addingTimeInterval(-73), updatedAt: .now
        )) {}
        ActivityRowView(activity: ExternalActivity(
            id: "2", title: "npm test", detail: "shop, exit code 1 after 12s",
            state: .failed, startedAt: .now.addingTimeInterval(-12), updatedAt: .now
        )) {}
    }
    .frame(width: 560)
    .background(V6Palette.ink)
}
