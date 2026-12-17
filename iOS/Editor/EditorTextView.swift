import UIKit

/// `UITextView` (TextKit 1) with a line-number gutter on the left and a layer behind the text
/// that shows what gets copied. Both follow the scroll position; the gutter takes the touches
/// in its column (the text's own tap / long-press gestures don't start there, scrolling does).
final class EditorTextView: UITextView {
    let gutter = LineGutterView()
    let highlight = CopyHighlightView()

    /// Undo history of the current tab (kept per tab by the coordinator).
    var tabUndoManager: UndoManager?
    /// ⌘⇧C on a hardware keyboard.
    var onCopyLinesCommand: (() -> Void)?
    /// The view got wider or narrower (rotation, iPad split view): the minimal look re-centers the text.
    var onWidthChange: (() -> Void)?
    private var lastWidth: CGFloat = 0

    init() {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)

        highlight.isUserInteractionEnabled = false
        highlight.isOpaque = false
        highlight.backgroundColor = .clear
        addSubview(highlight)
        addSubview(gutter)
        gutter.textView = self
        highlight.textView = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var undoManager: UndoManager? { tabUndoManager ?? super.undoManager }

    /// While the cursor controller drags its floating cursor, the real one is hidden. UIKit has
    /// no API for that: changing the tint would rebuild the keyboard bar (ending the drag), and
    /// `caretRect(for:)` is not what draws it, so the cursor's own view (UIStandardTextCursorView
    /// and its glow) is hidden; its blinking resets alpha, so `isHidden`. If a future iOS names it
    /// differently, the real cursor just stays visible during the drag.
    func setCaretHidden(_ hidden: Bool) {
        if !hidden {
            hiddenCaretViews.forEach { $0.value?.isHidden = false }
            hiddenCaretViews = []
            return
        }
        func visit(_ view: UIView) {
            if !view.isHidden, NSStringFromClass(type(of: view)).contains("TextCursor") {
                view.isHidden = true
                hiddenCaretViews.append(WeakView(value: view))
            }
            view.subviews.forEach(visit)
        }
        visit(self)
    }

    private struct WeakView { weak var value: UIView? }
    private var hiddenCaretViews: [WeakView] = []

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != lastWidth {
            lastWidth = bounds.width
            onWidthChange?()
        }
        // A scroll view's bounds origin is its scroll position: pin both views to the visible area.
        highlight.frame = bounds
        gutter.frame = CGRect(x: bounds.minX, y: bounds.minY, width: gutter.width, height: bounds.height)
        if subviews.first !== highlight { sendSubviewToBack(highlight) }
        if subviews.last !== gutter { bringSubviewToFront(gutter) }
        gutter.setNeedsDisplay()
        highlight.setNeedsDisplay()
    }

    /// Text gestures (place cursor, select, loupe) must not start in the gutter column; scrolling may.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer !== panGestureRecognizer, recognizer.view === self,
           recognizer.location(in: self).x - bounds.minX < gutter.width {
            return false
        }
        return super.gestureRecognizerShouldBegin(recognizer)
    }

    override var keyCommands: [UIKeyCommand]? {
        let copyLines = UIKeyCommand(
            title: String(localized: "Copy Lines"),
            action: #selector(copyLinesCommand),
            input: "c",
            modifierFlags: [.command, .shift]
        )
        copyLines.wantsPriorityOverSystemBehavior = true
        return [copyLines] + (super.keyCommands ?? [])
    }

    @objc private func copyLinesCommand() { onCopyLinesCommand?() }

    /// `true` while text arrives through the regular typing / paste path (so the coordinator can tell
    /// it apart from the keyboard's own substitutions).
    private(set) var isTypingText = false

    override func insertText(_ text: String) {
        isTypingText = true
        defer { isTypingText = false }
        super.insertText(text)
    }

    override func replace(_ range: UITextRange, withText text: String) {
        isTypingText = true
        defer { isTypingText = false }
        super.replace(range, withText: text)
    }

    override func paste(_ sender: Any?) {
        isTypingText = true
        defer { isTypingText = false }
        super.paste(sender)
    }

    // MARK: - Geometry (text view coordinates)

    /// Zero-based line at a y position.
    func line(atY y: CGFloat, index: LineIndex) -> Int {
        let containerY = y - textContainerInset.top
        let extra = layoutManager.extraLineFragmentRect
        if !extra.isEmpty, containerY >= extra.minY { return index.lineCount - 1 }
        guard textStorage.length > 0 else { return 0 }
        let glyph = layoutManager.glyphIndex(for: CGPoint(x: 0, y: max(containerY, 0)), in: textContainer)
        let character = layoutManager.characterIndexForGlyph(at: glyph)
        return index.lineIndex(containing: character)
    }

    /// Calls `body` for the first row of every line in the visible area, with the row's rect in
    /// text view coordinates (soft-wrapped continuation rows are skipped).
    func enumerateVisibleLineStarts(index: LineIndex, _ body: (_ line: Int, _ rowRect: CGRect) -> Void) {
        withoutActuallyEscaping(body) { body in enumerateLineStarts(index: index, body) }
    }

    private func enumerateLineStarts(index: LineIndex, _ body: @escaping (_ line: Int, _ rowRect: CGRect) -> Void) {
        let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top)
        let visible = bounds.offsetBy(dx: -origin.x, dy: -origin.y)
        if textStorage.length > 0 {
            let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: textContainer)
            layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, glyphRange, _ in
                let character = self.layoutManager.characterIndexForGlyph(at: glyphRange.location)
                let line = index.lineIndex(containing: character)
                guard index.lineStarts[line] == character else { return }
                body(line, rect.offsetBy(dx: origin.x, dy: origin.y))
            }
        }
        let extra = layoutManager.extraLineFragmentRect
        if !extra.isEmpty {
            body(index.lineCount - 1, extra.offsetBy(dx: origin.x, dy: origin.y))
        }
    }

    /// Row rects (text view coordinates) covered by a character range, one per visual row.
    func rowRects(for range: NSRange) -> [CGRect] {
        guard range.length > 0, NSMaxRange(range) <= textStorage.length else { return [] }
        let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top)
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rects: [CGRect] = []
        // One rect per visual row, as wide as the copied text on that row (not the full row).
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, rowGlyphs, _ in
            let part = NSIntersectionRange(rowGlyphs, glyphs)
            guard part.length > 0 else { return }
            let rect = self.layoutManager.boundingRect(forGlyphRange: part, in: self.textContainer)
            rects.append(rect.offsetBy(dx: origin.x, dy: origin.y))
        }
        return rects
    }
}
