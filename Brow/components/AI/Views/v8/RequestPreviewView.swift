import SwiftUI

/// The full content of a permission request. Scrolls on its own, so the buttons
/// below it never move out of reach.
struct RequestPreviewView: View {
    var preview: RequestPreview
    var maxHeight: CGFloat = 250

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch preview {
            case let .command(command, purpose):
                if let purpose { caption(purpose) }
                box { code(command) }
            case let .diff(path, lines):
                caption((path as NSString).abbreviatingWithTildeInPath).truncationMode(.head)
                box(inset: 0) { diff(lines) }
            case let .plan(plan):
                box { MarkdownText(markdown: plan) }
            case let .fields(fields):
                box { list(fields) }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(V6Palette.paper.opacity(0.6))
            .lineLimit(1)
            .help(text)
    }

    private func box<Content: View>(inset: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) -> some View {
        AutoHeightScrollView(maxHeight: maxHeight) {
            content().padding(inset).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(V6Palette.paper.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func code(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(V6Palette.paper.opacity(0.9))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func diff(_ lines: [RequestPreview.DiffLine]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // The sign carries the meaning for those who cannot tell the colors.
                    Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                        .foregroundStyle(tint(line.kind))
                    Text(line.text.isEmpty ? " " : line.text)
                        .foregroundStyle(V6Palette.paper.opacity(line.kind == .same ? 0.55 : 0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 1.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tint(line.kind).opacity(line.kind == .same ? 0 : 0.13))
            }
        }
        .padding(.vertical, 6)
    }

    private func tint(_ kind: RequestPreview.DiffLine.Kind) -> Color {
        switch kind {
        case .added: IslandStatus.completed
        case .removed: IslandStatus.waitingForApproval
        case .same: V6Palette.paper
        }
    }

    private func list(_ fields: [RequestPreview.Field]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(fields, id: \.name) { field in
                VStack(alignment: .leading, spacing: 1) {
                    if !field.name.isEmpty {
                        Text(field.name).font(.system(size: 10.5)).foregroundStyle(V6Palette.paper.opacity(0.5))
                    }
                    code(field.value)
                }
            }
        }
    }
}
