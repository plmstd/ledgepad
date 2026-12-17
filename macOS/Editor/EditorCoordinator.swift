import AppKit

/// Owns the AppKit text stack (TextKit 1: NSTextStorage → NSLayoutManager → NSTextContainer → NSTextView)
/// and switches its content between tabs. Selection, scroll position and undo history are kept per tab.
@MainActor
final class EditorCoordinator: NSObject, NSTextViewDelegate, NSLayoutManagerDelegate {
    let scrollView: NSScrollView
    let textView: LedgepadTextView
    let gutter: CopyGutterView

    var onChange: ((UUID, String) -> Void)?
    var onStatusChange: ((EditorStatus) -> Void)?
    /// Escape pressed in the editor.
    var onEscape: (() -> Void)?
    private(set) var currentTabID: UUID?
    private(set) var font: NSFont
    /// Selected skin (`nil` = System) and its AppKit colors.
    private(set) var theme: EditorTheme?
    private var colors = EditorColors(theme: nil)
    /// Copy without leading / trailing whitespace (setting). The gutter highlight follows it.
    var trimsCopiedLines = true {
        didSet {
            guard trimsCopiedLines != oldValue else { return }
            gutter.trimsWhitespace = trimsCopiedLines
            gutter.refreshHover()
        }
    }

    private var selections: [UUID: [NSValue]] = [:]
    /// Vertical scroll offset per tab (x is owned by AppKit: it accounts for the gutter/ruler).
    private var scrollOffsets: [UUID: CGFloat] = [:]
    private var undoManagers: [UUID: UndoManager] = [:]
    private let fallbackUndoManager = UndoManager()

    private var lineIndex = LineIndex("")
    private var documentStatistics = TextStatistics(document: "")
    private var statusWork: DispatchWorkItem?

    init(font: NSFont) {
        self.font = font

        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = false
        storage.addLayoutManager(layoutManager)

        let container = NSTextContainer(containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true // soft wrap
        layoutManager.addTextContainer(container)

        let textView = LedgepadTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        self.textView = textView
        self.scrollView = scrollView
        self.gutter = CopyGutterView(scrollView: scrollView, textView: textView)
        super.init()

        layoutManager.delegate = self
        configure(textView)
        textView.delegate = self

        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = colors.background
        scrollView.documentView = textView
        scrollView.verticalRulerView = gutter
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(clipViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        scrollView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollViewFrameDidChange(_:)),
            name: NSView.frameDidChangeNotification, object: scrollView
        )

        textView.onEscape = { [weak self] in
            self?.onEscape?()
        }
        gutter.onCopyLine = { [weak self] line in
            self?.copy(line)
        }
        textView.onCopyWithoutSelection = { [weak self] in
            self?.copyCurrentLine()
        }
        gutter.updateThickness()
    }

    private func configure(_ textView: LedgepadTextView) {
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 2, height: 14)

        // Plain text only
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsImageEditing = false
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.allowsDocumentBackgroundColorChange = false

        // No automatic substitutions – essential for API keys & commands
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.inlinePredictionType = .no
        textView.mathExpressionCompletionType = .no
        textView.writingToolsBehavior = .none

        // Editing features
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isEditable = true
        textView.isSelectable = true

        // Appearance
        textView.drawsBackground = true
        applyColors()
        applyFontAttributes()
    }

    // MARK: - Font

    private var paragraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = (font.pointSize * 0.23).rounded()
        return style
    }

    private var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: colors.text, .paragraphStyle: paragraphStyle]
    }

    private func applyFontAttributes() {
        let attributes = baseAttributes
        textView.font = font
        textView.defaultParagraphStyle = paragraphStyle
        textView.typingAttributes = attributes
        if let storage = textView.textStorage, storage.length > 0 {
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
    }

    /// Switches the editor font (⌘+ / ⌘− / Settings) and keeps the first visible line in place.
    func apply(font newFont: NSFont) {
        guard !newFont.isEqual(font) else { return }
        let anchor = firstVisibleCharacterIndex()
        font = newFont
        applyFontAttributes()
        scrollOffsets.removeAll() // offsets of other tabs were measured with the old font
        gutter.updateThickness()
        updateMargins() // the text column width follows the font size
        if let anchor { scrollToTop(characterIndex: anchor) }
        gutter.refreshHover()
    }

    private func firstVisibleCharacterIndex() -> Int? {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer,
              layoutManager.numberOfGlyphs > 0 else { return nil }
        let origin = textView.textContainerOrigin
        let point = NSPoint(x: 0, y: max(textView.visibleRect.minY - origin.y, 0))
        let glyph = layoutManager.glyphIndex(for: point, in: container)
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    private func scrollToTop(characterIndex: Int) {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        layoutManager.ensureLayout(for: container)
        let length = (textView.string as NSString).length
        guard characterIndex > 0, characterIndex < length else { return }
        let glyph = layoutManager.glyphIndexForCharacter(at: characterIndex)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let clipView = scrollView.contentView
        var origin = clipView.bounds.origin
        origin.y = fragment.minY + textView.textContainerOrigin.y - textView.textContainerInset.height
        clipView.scroll(to: origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    // MARK: - Look

    private(set) var look: EditorLook = .editor

    /// Switches between the minimal and the editor look (Settings › Style).
    func apply(look newLook: EditorLook) {
        guard newLook != look else { return }
        look = newLook
        textView.textContainerInset = NSSize(width: 2, height: newLook == .minimal ? 18 : 14)
        updateMargins()
        gutter.refreshHover()
        textView.needsDisplay = true
    }

    /// Minimal look: a text column of at most `font size × 52` points, centered in the window. The
    /// gutter is the left margin (the copy button appears in it on hover), the rest of the text view
    /// the right one. Editor look: the text runs to the right edge, after the line numbers.
    private func updateMargins() {
        guard let container = textView.textContainer else { return }
        let inset = textView.textContainerInset.width
        guard look == .minimal else {
            gutter.setMarginWidth(nil)
            if !container.widthTracksTextView {
                container.widthTracksTextView = true
                container.size = NSSize(width: max(textView.bounds.width - 2 * inset, 0), height: .greatestFiniteMagnitude)
            }
            return
        }
        let maxTextWidth = (font.pointSize * 52).rounded()
        let left = max(gutter.minimumMarginWidth, ((scrollView.frame.width - maxTextWidth) / 2).rounded(.down))
        gutter.setMarginWidth(left) // re-tiles the scroll view
        let minimumRight: CGFloat = 16
        let width = min(maxTextWidth, scrollView.contentSize.width - 2 * inset - minimumRight)
        container.widthTracksTextView = false
        let size = NSSize(width: max(width, 50), height: .greatestFiniteMagnitude)
        if container.size != size { container.size = size }
    }

    @objc private func scrollViewFrameDidChange(_ notification: Notification) {
        guard look == .minimal else { return }
        updateMargins()
    }

    // MARK: - Skin

    /// Switches the skin (Settings › Style).
    func apply(theme newTheme: EditorTheme?) {
        guard newTheme != theme else { return }
        theme = newTheme
        colors = EditorColors(theme: newTheme)
        applyColors()
        applyFontAttributes() // text color lives in the text attributes
        gutter.needsDisplay = true
        textView.needsDisplay = true
    }

    private func applyColors() {
        textView.backgroundColor = colors.background
        scrollView.backgroundColor = colors.background
        textView.textColor = colors.text
        textView.insertionPointColor = colors.cursor
        textView.selectedTextAttributes = theme == nil
            ? [.backgroundColor: NSColor.selectedTextBackgroundColor, .foregroundColor: NSColor.selectedTextColor]
            : [.backgroundColor: colors.selection]
        textView.highlightColor = colors.text
        gutter.colors = colors
    }

    // MARK: - Showing tabs

    /// Called from `updateNSView`. Switches tabs or applies external (synced) changes.
    func show(tabID: UUID?, content: String) {
        guard let tabID else { return }
        if tabID != currentTabID {
            saveViewState()
            currentTabID = tabID
            replaceText(with: content)
            restoreViewState(for: tabID)
            updateStatus(immediately: true)
        } else if !textView.hasMarkedText(), let edit = TextEdit.between(textView.string, content),
                  let storage = textView.textStorage {
            // Changed on another device (iCloud). Only the changed part is replaced, so the view
            // doesn't jump, and the cursor stays on the text it was on. (Not while an input method
            // is composing; the change is applied with the next update.)
            let old = textView.string
            let selections = textView.selectedRanges.map { NSValue(range: TextEdit.shift($0.rangeValue, from: old, to: content)) }
            let origin = scrollView.contentView.bounds.origin
            storage.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.replacement, attributes: baseAttributes))
            textChanged()
            textView.needsDisplay = true // the text may have gotten shorter (see `replaceText`)
            gutter.needsDisplay = true
            undoManagers[tabID]?.removeAllActions() // old undo steps no longer match the text
            textView.selectedRanges = clamped(selections)
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            updateStatus(immediately: true)
        }
    }

    private func replaceText(with text: String) {
        textView.string = text // does not register undo
        applyFontAttributes()
        textChanged()
        // NSTextView only redraws the lines of the new text: when it gets shorter, the strip at its
        // bottom edge would keep showing the previous tab's text.
        textView.needsDisplay = true
        gutter.needsDisplay = true
    }

    private func textChanged() {
        let string = textView.string
        lineIndex = LineIndex(string)
        documentStatistics = TextStatistics(document: string)
        gutter.lineIndex = lineIndex
        gutter.updateThickness()
        gutter.refreshHover()
    }

    private func saveViewState() {
        guard let currentTabID else { return }
        selections[currentTabID] = textView.selectedRanges
        scrollOffsets[currentTabID] = scrollView.contentView.bounds.origin.y
    }

    private func restoreViewState(for tabID: UUID) {
        textView.selectedRanges = clamped(selections[tabID] ?? [NSValue(range: NSRange(location: 0, length: 0))])
        if let layoutManager = textView.layoutManager, let container = textView.textContainer {
            layoutManager.ensureLayout(for: container)
        }
        let clipView = scrollView.contentView
        var origin = clipView.bounds.origin
        origin.y = scrollOffsets[tabID] ?? -scrollView.contentInsets.top
        clipView.scroll(to: origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    private func clamped(_ ranges: [NSValue]) -> [NSValue] {
        let length = (textView.string as NSString).length
        let result = ranges.map { value -> NSValue in
            let range = value.rangeValue
            let location = min(range.location, length)
            return NSValue(range: NSRange(location: location, length: min(range.length, length - location)))
        }
        return result.isEmpty ? [NSValue(range: NSRange(location: length, length: 0))] : result
    }

    // MARK: - Status bar

    /// Coalesces bursts of typing / selection changes into one status update.
    private func updateStatus(immediately: Bool = false) {
        statusWork?.cancel()
        if immediately {
            publishStatus()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.publishStatus() }
        statusWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private func publishStatus() {
        let string = textView.string as NSString
        var status = EditorStatus()
        status.document = documentStatistics
        status.cursor = CursorPosition(in: string, offset: textView.selectedRange().location, index: lineIndex)

        let selected = textView.selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        if let first = selected.first, let last = selected.last {
            status.cursor = CursorPosition(in: string, offset: first.location, index: lineIndex)
            status.selectionEnd = CursorPosition(lastCharacterOf: last, in: string, index: lineIndex)
            var total = TextStatistics(lines: 0, words: 0, characters: 0)
            for range in selected {
                let counts = TextStatistics(selection: string.substring(with: range))
                total.lines += counts.lines
                total.words += counts.words
                total.characters += counts.characters
            }
            status.selection = total
        }
        onStatusChange?(status)
    }

    // MARK: - Commands

    var currentUndoManager: UndoManager {
        guard let currentTabID else { return fallbackUndoManager }
        if let manager = undoManagers[currentTabID] { return manager }
        let manager = UndoManager()
        undoManagers[currentTabID] = manager
        return manager
    }

    func focus() {
        guard let window = textView.window else { return }
        if window.firstResponder !== textView {
            window.makeFirstResponder(textView)
        }
    }

    /// ⌘⇧C, and ⌘C without a selection – copies the logical line containing the insertion point.
    func copyCurrentLine() {
        let location = textView.selectedRange().location
        guard let line = textView.lineInfo(containing: location), !line.isBlank else {
            NSSound.beep()
            return
        }
        copy(line)
    }

    func performFindAction(_ action: NSTextFinder.Action) {
        focus()
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        textView.performTextFinderAction(sender)
    }

    /// Escape closes an open find bar first. Returns `false` if there was none.
    func dismissFindBar() -> Bool {
        guard scrollView.isFindBarVisible else { return false }
        performFindAction(.hideFindInterface)
        focus()
        return true
    }

    /// Copies the line without its trailing newline (and without leading / trailing whitespace when
    /// trimming is on); the gutter shows a checkmark and the copied text flashes briefly.
    private func copy(_ line: LogicalLineInfo) {
        let string = textView.string as NSString
        let range = LogicalLine.copyRange(line.contentRange, in: string, trimWhitespace: trimsCopiedLines)
        let text = string.substring(with: range)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        gutter.showCopied(paragraphStart: line.paragraphStart)
        textView.flashCopied(range)
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        textChanged()
        updateStatus()
        guard let currentTabID else { return }
        onChange?(currentTabID, textView.string)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        gutter.needsDisplay = true // highlights the current line number
        updateStatus()
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        currentUndoManager
    }

    // MARK: - Layout / scrolling → keep the gutter in sync

    nonisolated func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?, atEnd layoutFinishedFlag: Bool) {
        MainActor.assumeIsolated {
            gutter.needsDisplay = true
        }
    }

    @objc private func clipViewBoundsDidChange(_ notification: Notification) {
        gutter.refreshHover() // a different line may now be under the resting mouse
    }
}
