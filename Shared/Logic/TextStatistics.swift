import Foundation

/// Line, word and character counts shown in the status bar.
struct TextStatistics: Equatable, Sendable {
    var lines: Int
    var words: Int
    /// User-perceived characters (grapheme clusters), so "é" or an emoji counts once.
    var characters: Int

    init(lines: Int, words: Int, characters: Int) {
        self.lines = lines
        self.words = words
        self.characters = characters
    }

    /// Counts for a whole document. An empty document has one (empty) line, like the line numbers show.
    /// A trailing line break starts another, empty line.
    init<S: StringProtocol>(document text: S) {
        let counts = Self.count(text)
        self.init(lines: counts.lineBreaks + 1, words: counts.words, characters: counts.characters)
    }

    /// Counts for a selection: the number of lines the selection touches.
    /// A selection that ends right after a line break does not count the following line.
    init<S: StringProtocol>(selection text: S) {
        let counts = Self.count(text)
        let endsWithBreak = text.last?.isNewline ?? false
        let lines = text.isEmpty ? 0 : counts.lineBreaks + (endsWithBreak ? 0 : 1)
        self.init(lines: lines, words: counts.words, characters: counts.characters)
    }

    /// Words are runs of non-whitespace characters (like `wc -w`).
    private static func count<S: StringProtocol>(_ text: S) -> (lineBreaks: Int, words: Int, characters: Int) {
        var lineBreaks = 0
        var words = 0
        var characters = 0
        var inWord = false
        for character in text {
            characters += 1
            if character.isNewline { lineBreaks += 1 }
            if character.isWhitespace {
                inWord = false
            } else if !inWord {
                inWord = true
                words += 1
            }
        }
        return (lineBreaks, words, characters)
    }
}

/// Cursor position shown in the status bar (both one-based).
struct CursorPosition: Equatable, Sendable {
    var line: Int
    var column: Int

    /// - Parameters:
    ///   - text: The document as `NSString` (offsets are UTF-16, like `NSTextView` selections).
    ///   - offset: UTF-16 offset of the insertion point.
    ///   - index: Line index of the same text.
    init(in text: NSString, offset: Int, index: LineIndex) {
        let clamped = min(max(offset, 0), text.length)
        let lineIndex = index.lineIndex(containing: clamped)
        let lineStart = index.lineStarts[lineIndex]
        let prefix = text.substring(with: NSRange(location: lineStart, length: clamped - lineStart))
        line = lineIndex + 1
        column = prefix.count + 1
    }

    init(line: Int, column: Int) {
        self.line = line
        self.column = column
    }

    /// Position of the *last* character of a non-empty selection (so selecting columns 1…5
    /// reports column 5, not the insertion point after it). `nil` for an empty selection.
    init?(lastCharacterOf selection: NSRange, in text: NSString, index: LineIndex) {
        guard selection.length > 0, NSMaxRange(selection) <= text.length else { return nil }
        let last = text.rangeOfComposedCharacterSequence(at: NSMaxRange(selection) - 1).location
        self.init(in: text, offset: max(last, selection.location), index: index)
    }
}

/// Everything the status bar shows.
struct EditorStatus: Equatable, Sendable {
    /// Insertion point, or the start of the selection.
    var cursor = CursorPosition(line: 1, column: 1)
    /// Last selected character, `nil` without a selection.
    var selectionEnd: CursorPosition?
    var document = TextStatistics(lines: 1, words: 0, characters: 0)
    /// Counts of the selected text, `nil` without a selection.
    var selection: TextStatistics?
}
