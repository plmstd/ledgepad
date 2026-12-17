import Foundation

/// What gets copied for one or more whole lines (copy button / line-number gestures).
///
/// Without trimming the lines are copied exactly (with their original line breaks, without the last one).
/// With trimming the block is cleaned up the way you'd paste it into a terminal or a chat:
/// blank lines at the start and end are dropped, the indentation all lines share is removed
/// (relative indentation stays) and trailing spaces are cut from every line. For a single line
/// this is the same as trimming spaces and tabs at both ends.
struct LineCopy: Equatable {
    let text: String
    /// The copied part of each line (UTF-16), for the highlight. Empty parts are left out.
    let ranges: [NSRange]
    /// Zero-based lines this copy covers (for messages like "Lines 3–5 copied").
    let lines: ClosedRange<Int>

    init(lines requested: ClosedRange<Int>, in string: NSString, index: LineIndex, trimWhitespace: Bool) {
        let lower = min(max(requested.lowerBound, 0), index.lineCount - 1)
        let upper = min(max(requested.upperBound, lower), index.lineCount - 1)
        lines = lower...upper
        let contents = (lower...upper).map { LogicalLine.contentRange(in: string, at: index.lineStarts[$0]) }

        guard trimWhitespace else {
            let first = contents[0].location
            let end = NSMaxRange(contents[contents.count - 1])
            text = string.substring(with: NSRange(location: first, length: end - first))
            ranges = contents.filter { $0.length > 0 }
            return
        }

        // Trimmed (trailing whitespace removed) range of every line; whitespace-only lines become empty.
        let trimmedEnds = contents.map { NSMaxRange(LogicalLine.trimmedRange($0, in: string)) }
        let isBlank = contents.map { LogicalLine.trimmedRange($0, in: string).length == 0 }
        guard let first = isBlank.firstIndex(of: false), let last = isBlank.lastIndex(of: false) else {
            text = ""
            ranges = []
            return
        }

        // Indentation shared by all non-blank lines (compared character by character, so tabs and spaces don't mix).
        var common: [unichar]?
        for offset in first...last where !isBlank[offset] {
            let indent = Self.leadingWhitespace(of: contents[offset], in: string)
            common = common.map { Self.commonPrefix($0, indent) } ?? indent
        }
        let indentLength = common?.count ?? 0

        var pieces: [String] = []
        var copied: [NSRange] = []
        for offset in first...last {
            if isBlank[offset] {
                pieces.append("")
                continue
            }
            let start = contents[offset].location + indentLength
            let range = NSRange(location: start, length: trimmedEnds[offset] - start)
            pieces.append(string.substring(with: range))
            copied.append(range)
        }
        text = pieces.joined(separator: "\n")
        ranges = copied
    }

    private static func leadingWhitespace(of range: NSRange, in string: NSString) -> [unichar] {
        var result: [unichar] = []
        var location = range.location
        while location < NSMaxRange(range) {
            let character = string.character(at: location)
            guard let scalar = Unicode.Scalar(character), CharacterSet.whitespaces.contains(scalar) else { break }
            result.append(character)
            location += 1
        }
        return result
    }

    private static func commonPrefix(_ a: [unichar], _ b: [unichar]) -> [unichar] {
        Array(zip(a, b).prefix { $0 == $1 }.map(\.0))
    }
}
