import Foundation

/// Splits Claude's Markdown into the few block types worth telling apart in a
/// small panel. Inline markup is left to `AttributedString`.
enum MarkdownBlock: Equatable {
    case heading(String)
    /// `marker` is "•" or the item's number.
    case item(marker: String, text: String, level: Int)
    case code(String)
    case table([[String]])
    case paragraph(String)

    static func parse(_ markdown: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String]?

        func endParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph = []
        }

        for line in markdown.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    endParagraph()
                    code = []
                }
            } else if code != nil {
                code?.append(line)
            } else if trimmed.isEmpty {
                endParagraph()
            } else if let match = trimmed.firstMatch(of: /^#{1,6}\s+(.+)$/) {
                endParagraph()
                blocks.append(.heading(String(match.1)))
            } else if trimmed.hasPrefix("|") {
                endParagraph()
                // The line under the header only holds dashes.
                if trimmed.wholeMatch(of: /[|:\-\s]+/) != nil { continue }
                let row = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if case let .table(rows)? = blocks.last {
                    blocks[blocks.count - 1] = .table(rows + [row])
                } else {
                    blocks.append(.table([row]))
                }
            } else if let match = trimmed.firstMatch(of: /^([-*+]|\d+[.)])\s+(.+)$/) {
                endParagraph()
                let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                let marker = match.1.first?.isNumber == true ? String(match.1) : "•"
                blocks.append(.item(marker: marker, text: String(match.2), level: min(indent / 2, 3)))
            } else {
                paragraph.append(trimmed)
            }
        }
        endParagraph()
        if let code, !code.isEmpty { blocks.append(.code(code.joined(separator: "\n"))) }
        return blocks
    }
}
