import Foundation

/// Reads the short title Claude Code generates for a session ("Fix checkout
/// rounding"). No hook carries it; Claude Code appends it to the session's
/// transcript, again and again as the file grows.
enum ClaudeTranscript {
    /// Transcripts reach 100 MB. The newest title sits well inside this much of
    /// the end.
    private static let tailLength: UInt64 = 512 * 1024

    static func generatedTitle(path: String) -> String? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard let end = try? file.seekToEnd(),
              (try? file.seek(toOffset: end > tailLength ? end - tailLength : 0)) != nil,
              let tail = try? file.readToEnd()
        else { return nil }

        struct Entry: Decodable { let type: String; let aiTitle: String }
        let marker = Data(#""type":"ai-title""#.utf8)
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() where line.range(of: marker) != nil {
            guard let entry = try? JSONDecoder().decode(Entry.self, from: line), entry.type == "ai-title" else { continue }
            let title = entry.aiTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { return title }
        }
        return nil
    }
}
