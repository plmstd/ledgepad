import Foundation
import Testing

@Suite("Title derivation")
struct TabTitleTests {
    @Test func emptyContentHasNoTitle() {
        #expect(TabTitle.derive(from: "") == nil)
        #expect(TabTitle.derive(from: "   \n\t\n  ") == nil)
    }

    @Test func usesFirstNonEmptyLineTrimmed() {
        #expect(TabTitle.derive(from: "\n\n   export API_KEY=abc  \nsecond") == "export API_KEY=abc")
    }

    @Test func shortLinesAreKeptAsIs() {
        let line = String(repeating: "a", count: 30)
        #expect(TabTitle.derive(from: line) == line)
    }

    @Test func longLinesAreShortenedToThirtyCharacters() {
        let title = TabTitle.derive(from: "sk-proj-1234567890abcdefghijklmnopqrstuvwxyz")
        #expect(title == "sk-proj-1234567890abcdefghijk…")
        #expect(title?.count == 30)
    }

    @Test func handlesWindowsLineEndings() {
        #expect(TabTitle.derive(from: "\r\nfirst\r\nsecond") == "first")
    }

    @Test func previewSkipsTitleLine() {
        let preview = TabTitle.preview(from: "Title\n\nline 1\nline 2\nline 3\nline 4")
        #expect(preview == "line 1\nline 2\nline 3")
    }

    @Test func blankDetection() {
        #expect(TabTitle.isBlank(""))
        #expect(TabTitle.isBlank(" \n\t"))
        #expect(!TabTitle.isBlank(" x "))
    }
}

@Suite("Logical lines")
struct LogicalLineTests {
    @Test func copiesLineWithoutNewline() {
        let text = "first\nsecond line\nthird"
        #expect(LogicalLine.text(in: text, at: 8) == "second line")
        #expect(LogicalLine.text(in: text, at: 0) == "first")
        #expect(LogicalLine.text(in: text, at: (text as NSString).length) == "third")
    }

    @Test func stripsCRLF() {
        #expect(LogicalLine.text(in: "abc\r\ndef", at: 1) == "abc")
    }

    @Test func emptyTrailingLine() {
        let text = "abc\n"
        #expect(LogicalLine.text(in: text, at: 4) == "")
    }

    @Test func keepsInnerWhitespaceExactly() {
        #expect(LogicalLine.text(in: "  key = \"value\"  \nnext", at: 3) == "  key = \"value\"  ")
    }
}
