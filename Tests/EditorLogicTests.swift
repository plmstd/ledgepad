import CoreGraphics
import Foundation
import Testing

struct LineIndexTests {
    @Test func emptyTextHasOneLine() {
        let index = LineIndex("")
        #expect(index.lineStarts == [0])
        #expect(index.lineNumber(at: 0) == 1)
    }

    @Test func countsAllTerminators() {
        let index = LineIndex("a\nb\r\nc\rd\u{2028}e")
        #expect(index.lineStarts == [0, 2, 5, 7, 9])
        #expect(index.lineCount == 5)
    }

    @Test func trailingBreakStartsEmptyLine() {
        let index = LineIndex("one\ntwo\n")
        #expect(index.lineCount == 3)
        #expect(index.lineNumber(at: 8) == 3)
    }

    @Test func lookupUsesUTF16Offsets() {
        let text = "😀😀\nx" // each emoji is 2 UTF-16 units
        let index = LineIndex(text)
        #expect(index.lineStarts == [0, 5])
        #expect(index.lineNumber(at: 4) == 1) // the line break itself belongs to line 1
        #expect(index.lineNumber(at: 5) == 2)
        #expect(index.lineNumber(at: 99) == 2) // clamped
    }
}

struct TextStatisticsTests {
    @Test func emptyDocument() {
        #expect(TextStatistics(document: "") == TextStatistics(lines: 1, words: 0, characters: 0))
    }

    @Test func documentCounts() {
        let stats = TextStatistics(document: "Hello, world!\nsk-abc_123  done\n")
        #expect(stats.lines == 3)
        #expect(stats.words == 4)
        #expect(stats.characters == 31)
    }

    @Test func graphemesCountOnce() {
        let stats = TextStatistics(document: "é 👍🏽\r\n")
        #expect(stats.characters == 4) // é, space, emoji, CRLF
        #expect(stats.lines == 2)
        #expect(stats.words == 2)
    }

    @Test func selectionLines() {
        #expect(TextStatistics(selection: "").lines == 0)
        #expect(TextStatistics(selection: "abc").lines == 1)
        #expect(TextStatistics(selection: "abc\n").lines == 1)
        #expect(TextStatistics(selection: "abc\ndef").lines == 2)
    }

    @Test func cursorPosition() {
        let text = "first\nsé😀x" as NSString
        let index = LineIndex(text as String)
        #expect(CursorPosition(in: text, offset: 0, index: index) == CursorPosition(line: 1, column: 1))
        #expect(CursorPosition(in: text, offset: 6, index: index) == CursorPosition(line: 2, column: 1))
        // After "sé😀" (4 UTF-16 units, 3 characters) → column 4.
        #expect(CursorPosition(in: text, offset: 10, index: index) == CursorPosition(line: 2, column: 4))
    }
}

struct FontSizeStepsTests {
    @Test func stepsByWholePoints() {
        #expect(FontSizeSteps.larger(than: 15) == 16)
        #expect(FontSizeSteps.smaller(than: 15) == 14)
        #expect(FontSizeSteps.larger(than: 15.5) == 16)
        #expect(FontSizeSteps.smaller(than: 15.5) == 15)
    }

    @Test func staysInRange() {
        #expect(FontSizeSteps.larger(than: FontSizeSteps.range.upperBound) == FontSizeSteps.range.upperBound)
        #expect(FontSizeSteps.smaller(than: FontSizeSteps.range.lowerBound) == FontSizeSteps.range.lowerBound)
        #expect(FontSizeSteps.clamped(200) == FontSizeSteps.range.upperBound)
    }
}

struct WindowPlacementTests {
    let left = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let right = CGRect(x: 1440, y: -200, width: 2560, height: 1415)

    @Test func findsScreenWithLargestOverlap() {
        let frame = CGRect(x: 1300, y: 100, width: 600, height: 400) // mostly on the right screen
        #expect(WindowPlacement.screenIndex(for: frame, in: [left, right]) == 1)
        #expect(WindowPlacement.screenIndex(for: CGRect(x: 9000, y: 0, width: 10, height: 10), in: [left, right]) == nil)
    }

    @Test func keepsRelativePosition() {
        // Centered on the left screen → centered on the right screen.
        let frame = CGRect(x: 420, y: 237.5, width: 600, height: 400)
        let moved = WindowPlacement.frame(frame, from: left, to: right)
        #expect(moved.size == frame.size)
        #expect(moved.midX == right.midX)
        #expect(moved.midY == right.midY.rounded())
    }

    @Test func shrinksToSmallerScreen() {
        let frame = CGRect(x: 1500, y: 0, width: 2000, height: 1200)
        let moved = WindowPlacement.frame(frame, from: right, to: left)
        #expect(moved.width == left.width)
        #expect(moved.height == left.height)
        #expect(left.contains(moved))
    }

    @Test func centersWithoutSourceScreen() {
        let moved = WindowPlacement.frame(CGRect(x: -5000, y: 0, width: 600, height: 400), from: nil, to: left)
        #expect(moved == CGRect(x: 420, y: 238, width: 600, height: 400))
    }
}

struct TrimTests {
    private func trimmed(_ text: String) -> String {
        let ns = text as NSString
        return ns.substring(with: LogicalLine.trimmedRange(NSRange(location: 0, length: ns.length), in: ns))
    }

    @Test func trimsSpacesAndTabsAtBothEnds() {
        #expect(trimmed("    export KEY=1  \t") == "export KEY=1")
        #expect(trimmed("\u{00A0}x\u{2003}") == "x") // no-break space, em space
    }

    @Test func keepsInnerWhitespace() {
        #expect(trimmed("  a  b  ") == "a  b")
    }

    @Test func whitespaceOnlyBecomesEmpty() {
        let ns = "   " as NSString
        #expect(LogicalLine.trimmedRange(NSRange(location: 0, length: 3), in: ns).length == 0)
    }

    @Test func copyRangeRespectsSetting() {
        let ns = "x\n  indented  \ny" as NSString
        let content = LogicalLine.contentRange(in: ns, at: 4)
        #expect(ns.substring(with: LogicalLine.copyRange(content, in: ns, trimWhitespace: false)) == "  indented  ")
        #expect(ns.substring(with: LogicalLine.copyRange(content, in: ns, trimWhitespace: true)) == "indented")
    }
}

struct SelectionPositionTests {
    let text = "first\nsecond line\nthird" as NSString
    var index: LineIndex { LineIndex(text as String) }

    @Test func emptySelectionHasNoEnd() {
        #expect(CursorPosition(lastCharacterOf: NSRange(location: 3, length: 0), in: text, index: index) == nil)
    }

    @Test func endIsLastSelectedCharacter() {
        // "secon" = columns 1…5 of line 2
        let end = CursorPosition(lastCharacterOf: NSRange(location: 6, length: 5), in: text, index: index)
        #expect(end == CursorPosition(line: 2, column: 5))
    }

    @Test func multiLineSelection() {
        // From "st" in line 1 to "th" in line 3
        let end = CursorPosition(lastCharacterOf: NSRange(location: 3, length: 17), in: text, index: index)
        #expect(end == CursorPosition(line: 3, column: 2))
    }

    @Test func wholeLineIncludingBreakEndsOnThatLine() {
        // "first\n": the last selected character is the line break at column 6 of line 1
        let end = CursorPosition(lastCharacterOf: NSRange(location: 0, length: 6), in: text, index: index)
        #expect(end == CursorPosition(line: 1, column: 6))
    }

    @Test func emojiCountsAsOneColumn() {
        let emoji = "a😀b" as NSString
        let end = CursorPosition(lastCharacterOf: NSRange(location: 0, length: 3), in: emoji, index: LineIndex(emoji as String))
        #expect(end == CursorPosition(line: 1, column: 2)) // "a😀" → last character is the emoji in column 2
    }
}

struct EditorThemeTests {
    @Test func hexRoundTrip() {
        #expect(RGBColor(hex: 0x303841).hexString == "#303841")
        #expect(RGBColor(hexString: "#d8dee9")?.hexString == "#D8DEE9")
        #expect(RGBColor(hexString: "F9AE58") == RGBColor(hex: 0xF9AE58))
        #expect(RGBColor(hexString: "#12345") == nil)
        #expect(RGBColor(hexString: "zzzzzz") == nil)
    }

    @Test func componentsAreClamped() {
        let color = RGBColor(red: 1.4, green: -0.2, blue: 0.5)
        #expect(color.red == 1 && color.green == 0 && color.blue == 0.5)
    }

    @Test func darkDetection() {
        #expect(!EditorTheme.light.isDark)
        #expect(!EditorTheme.paper.isDark)
        #expect(EditorTheme.dark.isDark)
        #expect(EditorTheme.slate.isDark)
        #expect(EditorTheme.midnight.isDark)
    }

    @Test func presetsHaveUniqueIDsAndReadableText() {
        let ids = EditorTheme.presets.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(!ids.contains(EditorTheme.systemID) && !ids.contains(EditorTheme.customID))
        for theme in EditorTheme.presets {
            let (a, b) = (theme.text.luminance, theme.background.luminance)
            let contrast = (max(a, b) + 0.05) / (min(a, b) + 0.05)
            #expect(contrast >= 7, "\(theme.id): text contrast \(contrast)")
        }
    }

    @Test func roleSubscriptAndCodable() throws {
        var theme = EditorTheme.slate
        theme[.cursor] = RGBColor(hex: 0x112233)
        #expect(theme.cursor == RGBColor(hex: 0x112233))
        let decoded = try JSONDecoder().decode(EditorTheme.self, from: JSONEncoder().encode(theme))
        #expect(decoded == theme)
    }

    @Test func currentLineNumberIsBetweenNumberAndText() {
        let theme = EditorTheme.dark
        #expect(theme.currentLineNumber.luminance > theme.lineNumber.luminance)
        #expect(theme.currentLineNumber.luminance < theme.text.luminance)
    }
}

struct LineCopyTests {
    private func copy(_ text: String, _ lines: ClosedRange<Int>, trim: Bool = true) -> LineCopy {
        LineCopy(lines: lines, in: text as NSString, index: LineIndex(text), trimWhitespace: trim)
    }

    @Test func singleLineIsTrimmed() {
        let result = copy("a\n    indented   \nb", 1...1)
        #expect(result.text == "indented")
        #expect(result.ranges == [NSRange(location: 6, length: 8)])
    }

    @Test func blockKeepsRelativeIndentation() {
        let text = "x\n    if a {\n        b()   \n    }\ny"
        #expect(copy(text, 1...3).text == "if a {\n    b()\n}")
    }

    @Test func blankLinesAtTheEdgesAreDropped() {
        let text = "\n  \nfoo\n\nbar\n   \n"
        let result = copy(text, 0...5)
        #expect(result.text == "foo\n\nbar")
        #expect(result.ranges.count == 2)
    }

    @Test func onlyBlankLinesGiveNothing() {
        #expect(copy("a\n  \n\t\nb", 1...2).text == "")
    }

    @Test func mixedTabsAndSpacesOnlyShareTheirCommonPrefix() {
        // "\t a" and "\t\tb" share only "\t".
        #expect(copy("\t a\n\t\tb", 0...1).text == " a\n\tb")
    }

    @Test func untrimmedCopiesExactly() {
        let text = "a\r\n  b  \r\nc"
        #expect(copy(text, 0...1, trim: false).text == "a\r\n  b  ")
        #expect(copy(text, 1...1, trim: false).text == "  b  ")
    }

    @Test func rangeIsClampedToTheText() {
        let result = copy("one\ntwo", 1...9)
        #expect(result.lines == 1...1)
        #expect(result.text == "two")
    }
}
