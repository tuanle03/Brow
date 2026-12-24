import SwiftUI

struct MarkdownText: View {
    var markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(MarkdownBlock.parse(markdown).enumerated()), id: \.offset) { _, block in
                switch block {
                case let .heading(text):
                    inline(text).font(.system(size: 13, weight: .semibold)).padding(.top, 3)
                case let .item(marker, text, level):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(marker).foregroundStyle(V6Palette.paper.opacity(0.5)).monospacedDigit()
                        inline(text)
                    }
                    .padding(.leading, CGFloat(level) * 14)
                case let .code(text):
                    Text(text)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(V6Palette.paper.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                case let .table(rows):
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 5) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                            GridRow {
                                ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                    inline(cell).fontWeight(index == 0 ? .semibold : nil)
                                }
                            }
                        }
                    }
                    .font(.system(size: 11.5))
                case let .paragraph(text):
                    inline(text)
                }
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(V6Palette.paper.opacity(0.88))
        .lineSpacing(1.5)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ text: String) -> Text {
        Text((try? AttributedString(
            markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text))
    }
}
