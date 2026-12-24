import Foundation

/// What a permission request is about, in full: the user answers what they see.
enum RequestPreview: Equatable {
    case command(String, purpose: String?)
    case diff(path: String, lines: [DiffLine])
    case plan(String)
    /// Name and value of each input.
    case fields([Field])

    struct Field: Equatable {
        var name: String
        var value: String
    }

    struct DiffLine: Equatable {
        enum Kind { case same, removed, added }
        var kind: Kind
        var text: String
    }

    /// Longer than anyone reads in a notch. The rest is counted, not dropped silently.
    static let lineLimit = 400

    init(_ request: PermissionRequest) {
        let input = request.toolInput ?? [:]
        func text(_ key: String) -> String? {
            if case let .string(value)? = input[key], !value.isEmpty { value } else { nil }
        }
        switch request.toolName {
        case "Bash" where text("command") != nil:
            self = .command(text("command") ?? "", purpose: text("description"))
        case "ExitPlanMode" where text("plan") != nil:
            self = .plan(text("plan") ?? "")
        case "Write" where text("file_path") != nil:
            let lines = Self.lines(text("content") ?? "").map { DiffLine(kind: .added, text: $0) }
            self = .diff(path: text("file_path") ?? "", lines: Self.limited(lines))
        case "Edit" where text("file_path") != nil:
            self = .diff(
                path: text("file_path") ?? "",
                lines: Self.limited(Self.diff(from: text("old_string") ?? "", to: text("new_string") ?? ""))
            )
        case "MultiEdit" where text("file_path") != nil:
            var lines: [DiffLine] = []
            if case let .array(edits)? = input["edits"] {
                for case let .object(edit) in edits {
                    lines += Self.diff(
                        from: edit["old_string"]?.asDisplayString ?? "", to: edit["new_string"]?.asDisplayString ?? ""
                    )
                }
            }
            self = .diff(path: text("file_path") ?? "", lines: Self.limited(lines))
        default:
            let fields = input.keys.sorted().map { Field(name: $0, value: input[$0]?.asDisplayString ?? "") }
            self = .fields(fields.isEmpty ? [Field(name: "", value: request.summary)] : fields)
        }
    }

    static func diff(from old: String, to new: String) -> [DiffLine] {
        let old = lines(old), new = lines(new)
        var removed: Set<Int> = [], added: Set<Int> = []
        for change in new.difference(from: old) {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): added.insert(offset)
            }
        }
        var result: [DiffLine] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if removed.contains(i), i < old.count {
                result.append(DiffLine(kind: .removed, text: old[i]))
                i += 1
            } else if added.contains(j), j < new.count {
                result.append(DiffLine(kind: .added, text: new[j]))
                j += 1
            } else {
                result.append(DiffLine(kind: .same, text: new[j]))
                i += 1
                j += 1
            }
        }
        return result
    }

    private static func lines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    private static func limited(_ lines: [DiffLine]) -> [DiffLine] {
        guard lines.count > lineLimit else { return lines }
        return lines.prefix(lineLimit) + [DiffLine(kind: .same, text: "… \(lines.count - lineLimit) more lines")]
    }
}
