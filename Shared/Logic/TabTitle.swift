import Foundation

/// Title and preview derivation for tabs. The title is never stored.
enum TabTitle {
    static let maxLength = 30

    /// First non-empty line, trimmed and shortened to `maxLength` characters
    /// (including the trailing ellipsis). Returns `nil` for empty / whitespace-only content.
    static func derive(from content: String, maxLength: Int = maxLength) -> String? {
        guard let line = firstNonEmptyLines(in: content, count: 1).first else { return nil }
        return shorten(line, to: maxLength)
    }

    /// A few lines following the title line, used as preview in the history.
    static func preview(from content: String, maxLines: Int = 3, maxCharacters: Int = 240) -> String {
        let lines = firstNonEmptyLines(in: content, count: maxLines + 1).dropFirst()
        let joined = lines.joined(separator: "\n")
        guard joined.count > maxCharacters else { return joined }
        return String(joined.prefix(maxCharacters - 1)) + "…"
    }

    static func isBlank(_ text: String) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }

    static func shorten(_ text: String, to maxLength: Int) -> String {
        guard text.count > maxLength, maxLength > 1 else { return text }
        let head = text.prefix(maxLength - 1).trimmingCharacters(in: .whitespaces)
        return head + "…"
    }

    /// Scans lazily – only as far as needed – so it stays cheap for long tabs.
    private static func firstNonEmptyLines(in content: String, count: Int) -> [String] {
        var result: [String] = []
        var rest = Substring(content)
        while !rest.isEmpty, result.count < count {
            let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
            let trimmed = rest[..<end].trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { result.append(trimmed) }
            rest = end == rest.endIndex ? "" : rest[rest.index(after: end)...]
        }
        return result
    }
}
