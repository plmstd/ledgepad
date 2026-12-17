import Foundation
import Testing

@Suite("Text merge")
struct TextMergeTests {
    @Test func editBetweenVersions() {
        let edit = TextEdit.between("hello world", "hello brave world")
        #expect(edit == TextEdit(range: NSRange(location: 6, length: 0), replacement: "brave "))
        #expect(edit?.applied(to: "hello world") == "hello brave world")
        #expect(TextEdit.between("same", "same") == nil)
    }

    @Test func editNeverSplitsComposedCharacters() {
        let old = "a👍🏻b", new = "a👍🏿b"
        let edit = TextEdit.between(old, new)
        #expect(edit?.applied(to: old) == new)
        #expect(edit?.replacement == "👍🏿")
    }

    @Test func changesInDifferentLinesAreBothKept() {
        #expect(TextMerge.merge(base: "a\nb\nc", local: "a!\nb\nc", remote: "a\nb\nc?") == "a!\nb\nc?")
    }

    @Test func changesInAdjacentLinesAreBothKept() {
        #expect(TextMerge.merge(base: "milk\neggs", local: "milk 2l\neggs", remote: "milk\neggs x6") == "milk 2l\neggs x6")
    }

    @Test func oneSidedChangesAreTaken() {
        #expect(TextMerge.merge(base: "a", local: "a", remote: "b") == "b")
        #expect(TextMerge.merge(base: "a", local: "b", remote: "a") == "b")
        #expect(TextMerge.merge(base: "a", local: "b", remote: "b") == "b")
    }

    @Test func sameLineChangedOnBothSidesKeepsBothVersions() {
        #expect(TextMerge.merge(base: "list\nmilk\nend", local: "list\nmilk 2l\nend", remote: "list\noat milk\nend")
            == "list\nmilk 2l\noat milk\nend")
    }

    @Test func linesAddedAtTheEndOnBothSidesAreAllKept() {
        #expect(TextMerge.merge(base: "list\n", local: "list\nmilk", remote: "list\neggs") == "list\nmilk\neggs")
    }

    @Test func lineDeletedOnOneSideStaysDeleted() {
        #expect(TextMerge.merge(base: "a\nb\nc", local: "a\nc", remote: "a\nb\nc\nd") == "a\nc\nd")
    }

    @Test func lineChangedOnOneSideAndDeletedOnTheOtherKeepsTheChange() {
        #expect(TextMerge.merge(base: "a\nb\nc", local: "a\nc", remote: "a\nb!\nc") == "a\nb!\nc")
    }

    @Test func lineAddedNextToAChangedLine() {
        #expect(TextMerge.merge(base: "a\nb", local: "a!\nb", remote: "a\nnew\nb") == "a!\nnew\nb")
    }

    @Test func sameLineAddedOnBothSidesIsKeptOnce() {
        #expect(TextMerge.merge(base: "a", local: "a\nx", remote: "a\nx\ny") == "a\nx\ny")
        #expect(TextMerge.merge(base: "a\nb", local: "x\nb", remote: "x\nb") == "x\nb")
    }

    @Test func emptyTextOnBothSides() {
        #expect(TextMerge.merge(base: "", local: "mine", remote: "theirs") == "mine\ntheirs")
        #expect(TextMerge.merge(base: "", local: "", remote: "theirs") == "theirs")
    }

    @Test func unionKeepsSharedLinesOnce() {
        #expect(TextMerge.union("a\nb\nc", "a\nb\nc") == "a\nb\nc")
        #expect(TextMerge.union("a\nb", "a\nb\nc") == "a\nb\nc")
        #expect(TextMerge.union("a\nx\nc", "a\ny\nc") == "a\nx\ny\nc")
    }

    // MARK: - Cursor

    @Test func cursorStaysOnItsLineWhenOtherLinesChange() {
        let old = "one\ntwo\nthree"
        let new = "zero\none\ntwo!\nthree"
        // Cursor after "thr" in the last line.
        let cursor = NSRange(location: (old as NSString).range(of: "three").location + 3, length: 0)
        let shifted = TextEdit.shift(cursor, from: old, to: new)
        #expect(shifted.location == (new as NSString).range(of: "three").location + 3)
    }

    @Test func cursorStaysInItsLineWhenTextComesInBeforeAndAfter() {
        let old = "top\nmine\nbottom"
        let new = "top from iPhone\nmine\nbottom from iPhone"
        let cursor = NSRange(location: 8, length: 0) // end of "mine"
        #expect(TextEdit.shift(cursor, from: old, to: new) == NSRange(location: (new as NSString).range(of: "mine").location + 4, length: 0))
    }

    @Test func cursorOnAChangedLineKeepsItsColumn() {
        let old = "a\nmilk\nb"
        let new = "a\nmilk 2l\noat milk\nb"
        let cursor = NSRange(location: 2 + 4, length: 0) // end of "milk"
        #expect(TextEdit.shift(cursor, from: old, to: new) == NSRange(location: 2 + 4, length: 0))
    }

    @Test func cursorOnADeletedLineGoesToTheNextLine() {
        let old = "a\ngone\nb"
        let new = "a\nb"
        #expect(TextEdit.shift(NSRange(location: 4, length: 0), from: old, to: new) == NSRange(location: 2, length: 0))
    }
}
