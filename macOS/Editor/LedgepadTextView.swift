import AppKit

/// Geometry of one logical line (paragraph) as laid out by TextKit.
struct LogicalLineInfo {
    /// Character range without the line terminator.
    let contentRange: NSRange
    /// Start of the paragraph (stable key for the line while the text does not change).
    let paragraphStart: Int
    /// Line fragment of the *first* visual line, in text view coordinates.
    let firstLineRect: NSRect
    /// Union of all line fragments of the paragraph (soft-wrapped lines), in text view coordinates.
    let fullRect: NSRect
    let isBlank: Bool
}

/// Plain-text editor view with line geometry helpers for the gutter.
final class LedgepadTextView: NSTextView {
    /// Escape key (`cancelOperation:`), instead of NSTextView's default word completion.
    var onEscape: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    // MARK: - Clicking the empty last line

    /// A click in the empty last line (after a final line break) puts NSTextView's cursor before that
    /// line break, at the end of the line above. Here it stays in the line that was clicked.
    override func mouseDown(with event: NSEvent) {
        let clicksEmptyLastLine = event.clickCount == 1
            && event.modifierFlags.isDisjoint(with: [.shift, .command, .option, .control])
            && isInEmptyLastLine(convert(event.locationInWindow, from: nil))
        super.mouseDown(with: event) // returns after the mouse is released
        guard clicksEmptyLastLine else { return }
        let length = (string as NSString).length
        let selection = selectedRange()
        if selectedRanges.count == 1, selection.length == 0, selection.location == length - 1 {
            setSelectedRange(NSRange(location: length, length: 0))
        }
    }

    private func isInEmptyLastLine(_ point: NSPoint) -> Bool {
        guard string.hasSuffix("\n"), let layoutManager else { return false }
        let extra = layoutManager.extraLineFragmentRect
        guard extra.height > 0 else { return false }
        return point.y >= extra.minY + textContainerOrigin.y
    }

    // MARK: - ⌘C without a selection

    /// ⌘C with nothing selected (just the cursor in a line) copies that line, like a click on its
    /// line number. As soon as anything is selected, ⌘C copies the selection as usual.
    var onCopyWithoutSelection: (() -> Void)?

    private var hasNoSelection: Bool {
        selectedRanges.count == 1 && selectedRange().length == 0
    }

    override func copy(_ sender: Any?) {
        if hasNoSelection, let onCopyWithoutSelection {
            onCopyWithoutSelection()
        } else {
            super.copy(sender)
        }
    }

    /// NSTextView disables Copy without a selection, which would swallow ⌘C before `copy(_:)`.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)), hasNoSelection, onCopyWithoutSelection != nil {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    // MARK: - Copy highlight

    /// Ghost highlight of the line whose copy button is hovered: covers exactly the text that gets copied.
    struct CopyHighlight: Equatable {
        /// Characters that get copied (the line, possibly without leading / trailing whitespace).
        var range: NSRange
        var isPressed: Bool
        /// `true`: the highlight starts at the left edge and continues the gutter's ghost button.
        /// `false`: it starts at the first copied character (trimmed indentation is not highlighted).
        var joinsGutter: Bool

        static func alpha(pressed: Bool) -> CGFloat { pressed ? 0.16 : 0.08 }
    }

    /// Base color of the copy highlight (the skin's text color, drawn translucent).
    var highlightColor: NSColor = .labelColor {
        didSet { if copyHighlight != nil { setNeedsDisplay(visibleRect) } }
    }

    var copyHighlight: CopyHighlight? {
        didSet {
            guard copyHighlight != oldValue else { return }
            setNeedsDisplay(visibleRect)
        }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if let copyHighlight, let path = copyHighlightPath(for: copyHighlight.range, joinsGutter: copyHighlight.joinsGutter) {
            fill(path, alpha: CopyHighlight.alpha(pressed: copyHighlight.isPressed), in: context)
        }
        if let copyFlash, let path = copyHighlightPath(for: copyFlash.range, joinsGutter: false) {
            fill(path, alpha: copyFlash.alpha, in: context)
        }
    }

    private func fill(_ path: CGPath, alpha: CGFloat, in context: CGContext) {
        context.saveGState()
        context.addPath(path)
        context.setFillColor(highlightColor.withAlphaComponent(alpha).cgColor)
        context.fillPath()
        context.restoreGState()
    }

    // MARK: - Copy flash

    /// Short flash over text that was just copied, so it is clear what landed on the clipboard
    /// (mainly for ⌘C / ⌘⇧C, where no hover highlight shows it).
    private var copyFlash: (range: NSRange, alpha: CGFloat)?
    private var copyFlashTask: Task<Void, Never>?

    private static let flashPeakAlpha: CGFloat = 0.3
    private static let flashHold: Duration = .milliseconds(120)
    private static let flashFade: Double = 0.5

    func flashCopied(_ range: NSRange) {
        copyFlashTask?.cancel()
        copyFlash = (range, Self.flashPeakAlpha)
        setNeedsDisplay(visibleRect)
        copyFlashTask = Task { [weak self] in
            try? await Task.sleep(for: Self.flashHold)
            let start = Date()
            while !Task.isCancelled {
                let progress = min(Date().timeIntervalSince(start) / Self.flashFade, 1)
                guard let self else { return }
                // Ease out: fades quickly at first, then gently.
                let remaining = (1 - progress) * (1 - progress)
                self.copyFlash = progress < 1 ? (range, Self.flashPeakAlpha * remaining) : nil
                self.setNeedsDisplay(self.visibleRect)
                if progress >= 1 { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    /// One rounded shape covering every visual line of the copied text, each up to where its text ends.
    /// When joined to the gutter it starts left of the bounds (clipped), so it continues the gutter's
    /// part of the highlight seamlessly; otherwise each row starts just before its first copied character.
    private func copyHighlightPath(for range: NSRange, joinsGutter: Bool) -> CGPath? {
        guard let layoutManager, let textContainer, range.length > 0 else { return nil }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }

        let origin = textContainerOrigin
        let lineHeight = singleLineHeight
        let radius = CopyGutterView.ghostCornerRadius
        var fragments: [(top: CGFloat, bottom: CGFloat, textStart: CGFloat, textEnd: CGFloat)] = []
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, fragmentGlyphs, _ in
            let part = NSIntersectionRange(fragmentGlyphs, glyphs)
            guard part.length > 0 else { return }
            let used = layoutManager.boundingRect(forGlyphRange: part, in: textContainer)
            fragments.append((fragment.minY + origin.y, fragment.maxY + origin.y, used.minX + origin.x, used.maxX + origin.x))
        }
        guard let first = fragments.first, let last = fragments.last else { return nil }

        var path: CGPath?
        for (index, fragment) in fragments.enumerated() {
            // Same vertical extent as the gutter button: 2 pt above the first line, 2 pt below the last
            // line's text (fragments in between touch each other).
            let top = index == 0 ? first.top - 2 : fragment.top
            let bottom = index == fragments.count - 1 ? last.top + lineHeight + 2 : fragment.bottom
            let left = joinsGutter ? -radius * 2 : (fragment.textStart - 3).rounded()
            let rect = CGRect(x: left, y: top.rounded(), width: (fragment.textEnd + 4 - left).rounded(), height: (bottom - top).rounded())
            let piece = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            path = path.map { $0.union(piece) } ?? piece
        }
        return path
    }

    // MARK: - Line geometry (TextKit 1 line fragments)

    /// Logical line containing the character at `charIndex`.
    func lineInfo(containing charIndex: Int) -> LogicalLineInfo? {
        guard let layoutManager, textContainer != nil else { return nil }
        let string = self.string as NSString
        guard string.length > 0 else { return nil }
        let location = min(max(charIndex, 0), string.length)
        let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
        guard paragraph.length > 0 else { return nil } // empty last line after a trailing newline

        let glyphs = layoutManager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }

        let origin = textContainerOrigin
        let first = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            .offsetBy(dx: origin.x, dy: origin.y)
        let last = layoutManager.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            .offsetBy(dx: origin.x, dy: origin.y)

        let content = LogicalLine.contentRange(in: string, at: location)
        return LogicalLineInfo(
            contentRange: content,
            paragraphStart: paragraph.location,
            firstLineRect: first,
            fullRect: first.union(last),
            isBlank: TabTitle.isBlank(string.substring(with: content))
        )
    }

    /// Logical line at a vertical position (text view coordinates), or `nil` if there is none.
    func lineInfo(atY y: CGFloat) -> LogicalLineInfo? {
        guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else { return nil }
        let containerPoint = NSPoint(x: 0, y: y - textContainerOrigin.y)
        guard containerPoint.y >= 0 else { return nil }
        let glyph = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        let character = layoutManager.characterIndexForGlyph(at: glyph)
        guard let info = lineInfo(containing: character),
              y >= info.fullRect.minY, y < info.fullRect.maxY else { return nil }
        return info
    }

    /// Logical line under a point in window coordinates, limited to the visible area.
    func lineInfo(atWindowPoint point: NSPoint) -> LogicalLineInfo? {
        if let clip = enclosingScrollView?.contentView {
            let clipPoint = clip.convert(point, from: nil)
            guard clipPoint.y >= clip.bounds.minY, clipPoint.y < clip.bounds.maxY else { return nil }
        }
        return lineInfo(atY: convert(point, from: nil).y)
    }

    /// Height of one text line (without extra line spacing), used to center the gutter icon.
    var singleLineHeight: CGFloat {
        guard let layoutManager, let font else { return 16 }
        return layoutManager.defaultLineHeight(for: font)
    }
}
