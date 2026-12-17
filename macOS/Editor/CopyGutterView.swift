import AppKit

/// Line-number column left of the text (implemented as vertical ruler, so it scrolls in sync).
///
/// Line numbers count logical lines (soft-wrapped lines keep one number). Hovering a number turns it
/// into a copy button: the icon replaces the number, and a subtle "ghost" highlight runs from the button
/// across the line up to the end of its text (drawn by the text view), so it is clear what gets copied.
/// The highlight gets darker while pressed. Clicking copies the line; a checkmark confirms it.
///
/// In the minimal look there are no numbers: the column is just the left margin (its width set by
/// the editor, which centers the text), and the copy button appears next to the text on hover.
final class CopyGutterView: NSRulerView {
    weak var textView: LedgepadTextView?
    /// Called when the user clicks the copy button of a line.
    var onCopyLine: ((LogicalLineInfo) -> Void)?
    /// Line starts of the current text (kept up to date by the editor).
    var lineIndex = LineIndex("")
    /// Copying leaves out leading / trailing whitespace; the highlight shows only the copied part.
    var trimsWhitespace = true
    /// Colors of the current skin.
    var colors = EditorColors(theme: nil) {
        didSet { needsDisplay = true }
    }

    /// Mouse position in window coordinates while it is over the gutter.
    private var hoverLocation: NSPoint?
    /// Line the mouse went down on (button is "pressed" while the mouse stays on it).
    private var pressedParagraphStart: Int?
    private var copiedParagraphStart: Int?
    private var copiedResetWork: DispatchWorkItem?
    private var trackingArea: NSTrackingArea?
    private var thickness: CGFloat = 32
    /// Minimal look: no numbers, and this width (the left margin) instead of one fitting the numbers.
    private(set) var marginWidth: CGFloat?

    /// Two overlapping pages without a dog-ear.
    private static let copySymbol = "rectangle.portrait.on.rectangle.portrait"
    private static let leadingPadding: CGFloat = 16
    static let ghostCornerRadius: CGFloat = 5
    /// Gap between the numbers and the text; the minimal look keeps its copy button close to the text.
    private var trailingPadding: CGFloat { marginWidth == nil ? 12 : 8 }

    init(scrollView: NSScrollView, textView: LedgepadTextView) {
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        self.textView = textView
        clientView = textView
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        ruleThickness = thickness
        // Since macOS 14 views don't clip by default – without this the opaque
        // background fill would cover the whole window.
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var requiredThickness: CGFloat { thickness }

    // MARK: - Metrics (follow the editor font)

    private var font: NSFont { textView?.font ?? .monospacedSystemFont(ofSize: 13, weight: .regular) }

    private var iconPointSize: CGFloat { max(10, (font.pointSize * 0.8).rounded()) }

    /// Recomputes the width for the current font and number of lines (at least two digits).
    func updateThickness() {
        let width: CGFloat
        if let marginWidth {
            width = marginWidth
        } else {
            let digits = max(2, String(lineIndex.lineCount).count)
            let digitWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
            width = (Self.leadingPadding + CGFloat(digits) * digitWidth + trailingPadding).rounded(.up)
        }
        guard width != thickness else { return }
        thickness = width
        ruleThickness = width
        scrollView?.tile()
        needsDisplay = true
    }

    /// `nil`: line numbers (editor look). A width: minimal look with that left margin.
    func setMarginWidth(_ width: CGFloat?) {
        let changed = (width == nil) != (marginWidth == nil)
        marginWidth = width
        updateThickness()
        if changed { needsDisplay = true }
    }

    /// Smallest left margin of the minimal look: room for the copy button.
    var minimumMarginWidth: CGFloat {
        (Self.minimalButtonWidth(iconPointSize: iconPointSize) + 10).rounded(.up)
    }

    private static func minimalButtonWidth(iconPointSize: CGFloat) -> CGFloat {
        (iconPointSize + 12).rounded(.up)
    }

    // MARK: - State

    private func setHover(_ location: NSPoint?) {
        hoverLocation = location
        refreshHover()
    }

    /// Re-evaluates the hovered line (mouse moved, text changed, scrolled) and updates the
    /// highlight in the text view.
    func refreshHover() {
        let highlight = hoveredLine.map { line in
            LedgepadTextView.CopyHighlight(
                range: copyRange(for: line),
                isPressed: pressedParagraphStart == line.paragraphStart,
                joinsGutter: highlightJoinsGutter(for: line)
            )
        }
        textView?.copyHighlight = highlight
        needsDisplay = true
    }

    /// The part of the line that the copy button copies.
    private func copyRange(for line: LogicalLineInfo) -> NSRange {
        guard let textView else { return line.contentRange }
        return LogicalLine.copyRange(line.contentRange, in: textView.string as NSString, trimWhitespace: trimsWhitespace)
    }

    /// The highlight runs on from the button into the text only if the copied part starts at the
    /// beginning of the line. With trimmed indentation the button stands alone and the text
    /// highlight starts at the first copied character.
    private func highlightJoinsGutter(for line: LogicalLineInfo) -> Bool {
        copyRange(for: line).location == line.contentRange.location
    }

    /// Shows the checkmark for ~1 s on the given line.
    func showCopied(paragraphStart: Int) {
        copiedParagraphStart = paragraphStart
        needsDisplay = true
        copiedResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.copiedParagraphStart = nil
            self?.needsDisplay = true
        }
        copiedResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// Non-blank line under the mouse, if the mouse is over the gutter.
    private var hoveredLine: LogicalLineInfo? {
        #if DEBUG
        // `-LedgepadDebugGutterHover N` simulates hovering line N (for screenshots).
        let debugLine = UserDefaults.standard.integer(forKey: "LedgepadDebugGutterHover")
        if hoverLocation == nil, debugLine > 0, debugLine <= lineIndex.lineCount, let textView,
           let info = textView.lineInfo(containing: lineIndex.lineStarts[debugLine - 1]), !info.isBlank {
            return info
        }
        #endif
        guard let hoverLocation, let textView,
              let info = textView.lineInfo(atWindowPoint: hoverLocation), !info.isBlank else { return nil }
        return info
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        colors.background.setFill()
        bounds.intersection(dirtyRect).fill()
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView else { return }

        var copied: LogicalLineInfo?
        if let copiedParagraphStart, let info = textView.lineInfo(containing: copiedParagraphStart), !info.isBlank {
            copied = info
        }
        let hovered = hoveredLine

        // Lines whose number is replaced by a button.
        var replaced = Set<Int>()
        if let copied { replaced.insert(lineIndex.lineIndex(containing: copied.paragraphStart)) }
        if let hovered { replaced.insert(lineIndex.lineIndex(containing: hovered.paragraphStart)) }

        if marginWidth == nil {
            drawLineNumbers(in: textView, skipping: replaced)
        }

        if let copied {
            let isHovered = copied.paragraphStart == hovered?.paragraphStart
            drawButton(symbol: "checkmark", color: colors.text, ghost: isHovered ? .hover : nil, for: copied, in: textView)
        }
        if let hovered, hovered.paragraphStart != copied?.paragraphStart {
            let ghost: GhostState = pressedParagraphStart == hovered.paragraphStart ? .pressed : .hover
            drawButton(symbol: Self.copySymbol, color: colors.text, ghost: ghost, for: hovered, in: textView)
        }
    }

    private func drawLineNumbers(in textView: LedgepadTextView, skipping skipped: Set<Int>) {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        let origin = textView.textContainerOrigin
        let length = lineIndex.length
        let currentLine = lineIndex.lineIndex(containing: textView.selectedRange().location)

        let normal: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colors.lineNumber]
        let current: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colors.currentLineNumber]

        func draw(line: Int, fragmentTop: CGFloat) {
            guard !skipped.contains(line) else { return }
            let label = String(line + 1) as NSString
            let attributes = line == currentLine ? current : normal
            let size = label.size(withAttributes: attributes)
            let y = convert(NSPoint(x: 0, y: fragmentTop + origin.y), from: textView).y
            // Centered in the number column, so it lines up with the copy button that replaces it.
            let centerX = (Self.leadingPadding + thickness - trailingPadding) / 2
            label.draw(at: NSPoint(x: (centerX - size.width / 2).rounded(), y: y), withAttributes: attributes)
        }

        // Visible part of the text.
        var firstLine = 0
        var lastCharacter = 0
        if layoutManager.numberOfGlyphs > 0 {
            let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
            let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
            let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            firstLine = lineIndex.lineIndex(containing: characters.location)
            lastCharacter = NSMaxRange(characters)
        }

        var line = firstLine
        while line < lineIndex.lineCount {
            let start = lineIndex.lineStarts[line]
            if start >= length {
                // Empty last line (empty text or trailing line break) lives in the extra line fragment.
                let extra = layoutManager.extraLineFragmentRect
                if extra.height > 0 { draw(line: line, fragmentTop: extra.minY) }
                break
            }
            if start > lastCharacter { break }
            let glyph = layoutManager.glyphIndexForCharacter(at: start)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            draw(line: line, fragmentTop: fragment.minY)
            line += 1
        }
    }

    private enum GhostState { case hover, pressed }

    /// Button frame for a line: the number column, as tall as one text line (the icon is centered in it).
    private func buttonRect(for line: LogicalLineInfo, in textView: LedgepadTextView) -> NSRect {
        let lineTop = convert(line.firstLineRect, from: textView).minY
        let height = textView.singleLineHeight + 4
        var minX = Self.leadingPadding - 3
        let maxX = thickness - trailingPadding + 3
        if marginWidth != nil {
            // Right next to the text, however wide the margin is.
            minX = maxX - Self.minimalButtonWidth(iconPointSize: iconPointSize)
        }
        return NSRect(x: minX, y: (lineTop - 2).rounded(), width: maxX - minX, height: height.rounded())
    }

    private func drawButton(symbol: String, color: NSColor, ghost: GhostState?, for line: LogicalLineInfo, in textView: LedgepadTextView) {
        let frame = buttonRect(for: line, in: textView)

        if let ghost, !highlightJoinsGutter(for: line) {
            // Standalone ghost button (the text highlight starts further right, at the first copied character).
            colors.text.withAlphaComponent(LedgepadTextView.CopyHighlight.alpha(pressed: ghost == .pressed)).setFill()
            NSBezierPath(roundedRect: frame, xRadius: Self.ghostCornerRadius, yRadius: Self.ghostCornerRadius).fill()
        } else if let ghost {
            // Left part of the highlight: rounded on the left, open to the right edge where the
            // text view continues it (the overhang is clipped, so the right corners stay square).
            // It spans all visual lines of a soft-wrapped line, like the text part.
            var ghostFrame = frame
            ghostFrame.size.width = bounds.maxX + Self.ghostCornerRadius * 2 - frame.minX
            let lastLineTop = convert(line.fullRect, from: textView).maxY - line.firstLineRect.height
            ghostFrame.size.height = (lastLineTop + textView.singleLineHeight + 2).rounded() - ghostFrame.minY
            colors.text.withAlphaComponent(LedgepadTextView.CopyHighlight.alpha(pressed: ghost == .pressed)).setFill()
            NSBezierPath(roundedRect: ghostFrame, xRadius: Self.ghostCornerRadius, yRadius: Self.ghostCornerRadius).fill()
        }

        let configuration = NSImage.SymbolConfiguration(pointSize: iconPointSize, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return }
        let size = image.size
        let iconFrame = NSRect(
            x: (frame.midX - size.width / 2).rounded(),
            y: (frame.midY - size.height / 2).rounded(),
            width: size.width,
            height: size.height
        )
        image.draw(in: iconFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { setHover(event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { setHover(event.locationInWindow) }
    override func mouseExited(with event: NSEvent) {
        pressedParagraphStart = nil
        setHover(nil)
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        hoverLocation = event.locationInWindow
        pressedParagraphStart = hoveredLine?.paragraphStart
        refreshHover()
    }

    override func mouseDragged(with event: NSEvent) {
        setHover(bounds.contains(convert(event.locationInWindow, from: nil)) ? event.locationInWindow : nil)
    }

    /// Like a regular button: copies only if the mouse is released on the same line.
    override func mouseUp(with event: NSEvent) {
        defer {
            pressedParagraphStart = nil
            refreshHover()
        }
        guard let pressed = pressedParagraphStart,
              bounds.contains(convert(event.locationInWindow, from: nil)),
              let line = hoveredLine, line.paragraphStart == pressed else { return }
        onCopyLine?(line)
    }
}
