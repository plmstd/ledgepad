import Foundation

/// Helpers for "logical lines" (paragraphs up to the line break), using UTF-16
/// offsets so they match `NSTextView` / TextKit ranges.
enum LogicalLine {
    /// Range of the logical line containing `location`, *without* its line terminator.
    static func contentRange(in string: NSString, at location: Int) -> NSRange {
        let loc = min(max(location, 0), string.length)
        let paragraph = string.paragraphRange(for: NSRange(location: loc, length: 0))
        var end = NSMaxRange(paragraph)
        while end > paragraph.location, isTerminator(string.character(at: end - 1)) {
            end -= 1
        }
        return NSRange(location: paragraph.location, length: end - paragraph.location)
    }

    /// Text of the logical line containing `location`, exactly, without the trailing newline.
    static func text(in string: String, at location: Int) -> String {
        let ns = string as NSString
        return ns.substring(with: contentRange(in: ns, at: location))
    }

    /// `range` without leading and trailing whitespace (spaces, tabs, other Unicode spaces).
    /// A range containing only whitespace becomes empty.
    static func trimmedRange(_ range: NSRange, in string: NSString) -> NSRange {
        let whitespace = CharacterSet.whitespaces
        var start = range.location
        var end = NSMaxRange(range)
        while start < end, let scalar = Unicode.Scalar(string.character(at: start)), whitespace.contains(scalar) {
            start += 1
        }
        while end > start, let scalar = Unicode.Scalar(string.character(at: end - 1)), whitespace.contains(scalar) {
            end -= 1
        }
        return NSRange(location: start, length: end - start)
    }

    /// The part of a line that gets copied: the whole line, or trimmed when `trimWhitespace` is on.
    static func copyRange(_ contentRange: NSRange, in string: NSString, trimWhitespace: Bool) -> NSRange {
        trimWhitespace ? trimmedRange(contentRange, in: string) : contentRange
    }

    private static func isTerminator(_ c: unichar) -> Bool {
        c == 0x0A || c == 0x0D || c == 0x85 || c == 0x2028 || c == 0x2029
    }
}
