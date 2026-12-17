import UIKit

/// Owns the `EditorTextView`, switches its content between tabs (selection, scroll position and
/// undo history are kept per tab) and implements line copying.
@MainActor
final class EditorCoordinator: NSObject, UITextViewDelegate, NSTextStorageDelegate {
    let textView = EditorTextView()

    var onChange: ((UUID, String) -> Void)?
    var onStatusChange: ((EditorStatus) -> Void)?
    var onCopy: ((CopyResult) -> Void)?
    /// Pinch: new font size.
    var onFontSizeChange: ((Double) -> Void)?

    var trimsCopiedLines = true

    private(set) var font: UIFont
    private var theme: EditorTheme??
    private var colors = EditorColors(theme: nil)
    private var lineIndex = LineIndex("")
    private var documentStatistics = TextStatistics(lines: 1, words: 0, characters: 0)

    private var currentTabID: UUID?
    private var undoManagers: [UUID: UndoManager] = [:]
    private var viewStates: [UUID: (selection: NSRange, offset: CGPoint)] = [:]
    private var statusWork: DispatchWorkItem?
    private var pinchStartSize: CGFloat?

    enum CopyResult: Equatable {
        case copied(lines: ClosedRange<Int>)
        case nothing
    }

    init(font: UIFont) {
        self.font = font
        super.init()
        configure()
    }

    private func configure() {
        let textView = self.textView
        textView.delegate = self
        textView.textStorage.delegate = self
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.contentInsetAdjustmentBehavior = .never
        textView.textContainer.lineFragmentPadding = 4

        // Plain text: no automatic substitutions of any kind (same as the Mac app).
        textView.autocorrectionType = .no
        textView.autocapitalizationType = .none
        textView.spellCheckingType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.dataDetectorTypes = []
        textView.inlinePredictionType = .no
        textView.writingToolsBehavior = .none

        textView.gutter.onTapLine = { [weak self] line in self?.copyLines(line...line) }
        textView.gutter.onDragChanged = { [weak self] lines in self?.preview(lines) }
        textView.gutter.onDragEnded = { [weak self] lines in self?.copyLines(lines) }
        textView.onCopyLinesCommand = { [weak self] in self?.copySelectedLines() }
        textView.onWidthChange = { [weak self] in
            guard let self, self.look == .minimal else { return }
            self.updateInsets()
        }

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        textView.addGestureRecognizer(pinch)

        textView.inputAccessoryView = makeKeyboardBar()
        applyColors()
        applyFontAttributes()
        updateInsets()
    }

    // MARK: - Font & skin

    private var paragraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = (font.pointSize * 0.23).rounded()
        return style
    }

    private var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: colors.text, .paragraphStyle: paragraphStyle]
    }

    func apply(font newFont: UIFont) {
        guard newFont != font else { return }
        font = newFont
        applyFontAttributes()
        updateInsets()
    }

    func apply(theme newTheme: EditorTheme?) {
        guard theme == nil || theme! != newTheme else { return }
        theme = .some(newTheme)
        colors = EditorColors(theme: newTheme)
        applyColors()
        applyFontAttributes()
    }

    private func applyColors() {
        textView.backgroundColor = colors.background
        textView.tintColor = colors.cursor
        textView.gutter.colors = colors
        textView.highlight.color = colors.text
        textView.keyboardAppearance = colors.prefersDark == true ? .dark : .default
    }

    private func applyFontAttributes() {
        textView.font = font
        textView.typingAttributes = baseAttributes
        let storage = textView.textStorage
        if storage.length > 0 {
            let selection = textView.selectedRange
            storage.beginEditing()
            storage.setAttributes(baseAttributes, range: NSRange(location: 0, length: storage.length))
            storage.endEditing()
            textView.selectedRange = selection
        }
        textView.gutter.font = font
        textView.gutter.setNeedsDisplay()
    }

    // MARK: - Look

    private(set) var look: EditorLook = .editor

    /// Minimal or editor look (Settings).
    func apply(look newLook: EditorLook) {
        guard newLook != look else { return }
        look = newLook
        updateInsets()
    }

    /// Editor look: line numbers, then the text up to the right edge. Minimal look: no numbers, a
    /// narrow margin, and on wide screens (iPad) a text column of at most `font size × 52` points,
    /// centered; the left margin is the gutter, so tapping it still copies lines.
    private func updateInsets() {
        textView.gutter.lineIndex = lineIndex
        var right: CGFloat = 12
        var gap: CGFloat = 4 // between the gutter and the text
        if look == .minimal {
            // Tight like Notes: the text starts about 23 pt from the edge (margin + line fragment
            // padding); the margin is just wide enough for the copy marks.
            let width = textView.bounds.width
            let maxTextWidth = (font.pointSize * 52).rounded()
            let gutter = textView.gutter
            let margin = max(gutter.minimalColumnWidth, ((width - maxTextWidth) / 2).rounded(.down))
            gutter.setMarginWidth(margin)
            gap = 0
            right = max(10, width - margin - maxTextWidth)
        } else {
            textView.gutter.setMarginWidth(nil)
        }
        textView.gutter.updateWidth()
        let inset = UIEdgeInsets(top: 10, left: textView.gutter.width + gap, bottom: 16, right: right)
        if textView.textContainerInset != inset {
            textView.textContainerInset = inset
        }
        textView.setNeedsLayout()
    }

    // MARK: - Tabs

    /// Set while text from another device is put in, so it isn't mistaken for the keyboard's period shortcut.
    private var isApplyingExternalChange = false

    func show(tabID: UUID?, content: String) {
        guard let tabID else { return }
        if tabID != currentTabID {
            saveViewState()
            currentTabID = tabID
            replaceText(with: content)
            textView.tabUndoManager = undoManager(for: tabID)
            restoreViewState(for: tabID)
            updateStatus(immediately: true)
            #if DEBUG
            if let spec = UserDefaults.standard.string(forKey: "LedgepadDebugMarkLines") {
                let numbers = spec.split(separator: ",").compactMap { Int($0) }
                if numbers.count == 2 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        self?.textView.gutter.debugMark((numbers[0] - 1)...(numbers[1] - 1))
                    }
                }
            }
            #endif
        } else if textView.markedTextRange == nil, let edit = TextEdit.between(textView.text, content) {
            // Changed on another device (iCloud). Only the changed part is replaced, so the view
            // doesn't jump, and the cursor stays on the text it was on. (Not while the keyboard is
            // composing a word; the change is applied with the next update.)
            let selection = TextEdit.shift(textView.selectedRange, from: textView.text, to: content)
            let offset = textView.contentOffset
            textView.highlight.clear()
            isApplyingExternalChange = true
            textView.textStorage.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.replacement, attributes: baseAttributes))
            isApplyingExternalChange = false
            textChanged()
            undoManagers[tabID]?.removeAllActions() // old undo steps no longer match the text
            textView.selectedRange = clamped(selection)
            textView.contentOffset = offset
            updateStatus(immediately: true)
        }
    }

    private func replaceText(with content: String) {
        textView.highlight.clear()
        textView.textStorage.setAttributedString(NSAttributedString(string: content, attributes: baseAttributes))
        textChanged()
    }

    private func undoManager(for tabID: UUID) -> UndoManager {
        if let manager = undoManagers[tabID] { return manager }
        let manager = UndoManager()
        undoManagers[tabID] = manager
        return manager
    }

    private func saveViewState() {
        guard let currentTabID else { return }
        viewStates[currentTabID] = (textView.selectedRange, textView.contentOffset)
    }

    private func restoreViewState(for tabID: UUID) {
        if let state = viewStates[tabID] {
            textView.selectedRange = clamped(state.selection)
            textView.layoutIfNeeded()
            textView.contentOffset = state.offset
        } else {
            textView.selectedRange = NSRange(location: 0, length: 0)
            textView.contentOffset = .zero
        }
    }

    private func clamped(_ range: NSRange) -> NSRange {
        let length = textView.textStorage.length
        let location = min(range.location, length)
        return NSRange(location: location, length: min(range.length, length - location))
    }

    // MARK: - Editing

    func textViewDidChange(_ textView: UITextView) {
        textChanged()
        if let currentTabID { onChange?(currentTabID, textView.text) }
        updateStatus()
    }

    /// iOS turns two spaces into ". " (keyboard "." shortcut, not switchable per text view): on the second
    /// space it replaces the first one with a period straight in the text storage, bypassing the delegate,
    /// then inserts the second space normally. In a plain text / code scratchpad that's never wanted, so
    /// a period that appears without being typed is turned back into the space it replaced.
    nonisolated func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorage.EditActions,
                                 range: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters), delta == 0, range.length == 1,
              (storage.string as NSString).character(at: range.location) == 0x2E // "."
        else { return }
        MainActor.assumeIsolated {
            guard !textView.isTypingText, !isApplyingExternalChange else { return }
            DispatchQueue.main.async { [weak self] in self?.revertPeriodShortcut(at: range.location) }
        }
    }

    private func revertPeriodShortcut(at location: Int) {
        let textView = self.textView
        guard location < textView.textStorage.length,
              (textView.text as NSString).character(at: location) == 0x2E,
              let start = textView.position(from: textView.beginningOfDocument, offset: location),
              let end = textView.position(from: start, offset: 1),
              let period = textView.textRange(from: start, to: end)
        else { return }
        textView.replace(period, withText: " ")
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        updateStatus()
    }

    private func textChanged() {
        let text = textView.text ?? ""
        lineIndex = LineIndex(text)
        documentStatistics = TextStatistics(document: text)
        updateInsets()
        textView.gutter.setNeedsDisplay()
    }

    func focus() {
        textView.becomeFirstResponder()
    }

    // MARK: - Status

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
        let string = (textView.text ?? "") as NSString
        let selection = clamped(textView.selectedRange)
        var status = EditorStatus()
        status.document = documentStatistics
        status.cursor = CursorPosition(in: string, offset: selection.location, index: lineIndex)
        if selection.length > 0 {
            status.selectionEnd = CursorPosition(lastCharacterOf: selection, in: string, index: lineIndex)
            status.selection = TextStatistics(selection: string.substring(with: selection))
        }
        textView.gutter.currentLine = lineIndex.lineIndex(containing: selection.location)
        onStatusChange?(status)
    }

    // MARK: - Copying lines

    private func lineCopy(_ lines: ClosedRange<Int>) -> LineCopy {
        LineCopy(lines: lines, in: (textView.text ?? "") as NSString, index: lineIndex, trimWhitespace: trimsCopiedLines)
    }

    /// Live preview while dragging over the line numbers.
    private func preview(_ lines: ClosedRange<Int>?) {
        guard let lines else {
            textView.highlight.clear()
            return
        }
        textView.highlight.show(lineCopy(lines).ranges)
    }

    func copyLines(_ lines: ClosedRange<Int>) {
        let copy = lineCopy(lines)
        guard !copy.text.isEmpty else {
            textView.highlight.clear()
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onCopy?(.nothing)
            return
        }
        UIPasteboard.general.string = copy.text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        textView.highlight.flash(copy.ranges)
        textView.gutter.showCopied(copy.lines)
        onCopy?(.copied(lines: copy.lines))
    }

    /// The lines touched by the selection (or the cursor's line).
    func copySelectedLines() {
        let selection = clamped(textView.selectedRange)
        let first = lineIndex.lineIndex(containing: selection.location)
        let lastOffset = selection.length > 0 ? NSMaxRange(selection) - 1 : selection.location
        let last = lineIndex.lineIndex(containing: lastOffset)
        copyLines(first...max(first, last))
    }

    /// Deletes the whole lines touched by the selection (or the cursor's line), with their line break,
    /// as one undoable step. The cursor ends up where the next line now starts.
    func deleteSelectedLines() {
        let text = (textView.text ?? "") as NSString
        let selection = clamped(textView.selectedRange)
        let first = lineIndex.lineIndex(containing: selection.location)
        let lastOffset = selection.length > 0 ? NSMaxRange(selection) - 1 : selection.location
        let last = max(first, lineIndex.lineIndex(containing: lastOffset))
        var start = lineIndex.lineStarts[first]
        let end = last + 1 < lineIndex.lineCount ? lineIndex.lineStarts[last + 1] : text.length
        // The last lines have no break of their own: take the one before them instead, so no empty
        // line is left behind.
        if end == text.length, first > 0 {
            let crlf = start >= 2 && text.character(at: start - 2) == 0x0D && text.character(at: start - 1) == 0x0A
            start -= crlf ? 2 : 1
        }
        guard end > start else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        replaceUndoably(NSRange(location: start, length: end - start), with: "",
                        selectingAfter: NSRange(location: start, length: 0))
        textView.scrollRangeToVisible(textView.selectedRange)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Replaces text with its own undo step (with redo), because changes made in code don't land in
    /// the text view's undo history. Undo also puts the cursor or selection back where it was.
    private func replaceUndoably(_ range: NSRange, with replacement: String, selectingAfter selection: NSRange) {
        let storage = textView.textStorage
        let removed = (storage.string as NSString).substring(with: range)
        let selectionBefore = textView.selectedRange
        textView.undoManager?.registerUndo(withTarget: self) { coordinator in
            coordinator.replaceUndoably(NSRange(location: range.location, length: (replacement as NSString).length),
                                        with: removed, selectingAfter: selectionBefore)
        }
        textView.highlight.clear()
        storage.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: baseAttributes))
        textView.selectedRange = clamped(selection)
        textViewDidChange(textView)
    }

    /// "Copy Lines" in the edit menu of a selection.
    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        let copyLines = UIAction(title: String(localized: "Copy Lines"), image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")) { [weak self] _ in
            self?.copySelectedLines()
        }
        return UIMenu(children: [copyLines] + suggestedActions)
    }

    // MARK: - Keyboard bar

    private func makeKeyboardBar() -> UIView {
        let cursorPad = CursorPadView()
        cursorPad.onBegin = { [weak self] in self?.beginCursorDrag() }
        cursorPad.onMove = { [weak self, weak cursorPad] dx, dy in
            if self?.dragCursor(dx: dx, dy: dy) == true { cursorPad?.tick() }
        }
        cursorPad.onEnd = { [weak self] in self?.endCursorDrag() }
        cursorPad.onStepLine = { [weak self] lines in self?.stepCursor(lines: lines) }
        return KeyboardBarView(controls: [
            KeyboardBarView.button(symbol: "arrow.uturn.backward", label: String(localized: "Undo")) { [weak self] in
                self?.textView.undoManager?.undo()
            },
            KeyboardBarView.button(symbol: "arrow.uturn.forward", label: String(localized: "Redo")) { [weak self] in
                self?.textView.undoManager?.redo()
            },
            cursorPad,
            KeyboardBarView.button(symbol: "rectangle.portrait.on.rectangle.portrait", label: String(localized: "Copy Lines")) { [weak self] in
                self?.copySelectedLines()
            },
            KeyboardBarView.button(symbol: "clipboard", label: String(localized: "Paste")) { [weak self] in
                self?.textView.paste(nil)
            },
            KeyboardBarView.button(symbol: "selection.pin.in.out", label: String(localized: "Select All")) { [weak self] in
                self?.textView.selectAll(nil)
            },
            KeyboardBarView.button(symbol: "text.badge.minus", label: String(localized: "Delete Line")) { [weak self] in
                self?.deleteSelectedLines()
            },
        ], trailing: KeyboardBarView.button(symbol: "keyboard.chevron.compact.down", label: String(localized: "Hide Keyboard")) { [weak self] in
            self?.textView.resignFirstResponder()
        })
    }

    // MARK: - Cursor controller

    /// Where the finger "is" in the text (text view coordinates) while dragging. A cursor of our
    /// own floats there freely (the real one is hidden meanwhile); only on release is the cursor
    /// put at the character nearest to it, and the floating one glides into that spot.
    private var cursorDragPoint: CGPoint?
    private var cursorDragLine: Int?
    private var floatingCursor: UIView?

    private func beginCursorDrag() {
        guard cursorDragPoint == nil, let range = textView.selectedTextRange else { return }
        let caret = textView.caretRect(for: range.end)
        cursorDragPoint = CGPoint(x: caret.midX, y: caret.midY)
        cursorDragLine = nil

        floatingCursor?.removeFromSuperview()
        let cursor = UIView(frame: caret)
        cursor.backgroundColor = colors.cursor
        cursor.layer.cornerRadius = caret.width / 2
        cursor.layer.shadowColor = UIColor.black.cgColor
        cursor.layer.shadowOpacity = 0.25
        cursor.layer.shadowRadius = 3
        cursor.layer.shadowOffset = CGSize(width: 0, height: 2)
        cursor.isUserInteractionEnabled = false
        textView.addSubview(cursor)
        floatingCursor = cursor
        textView.setCaretHidden(true)
        UIView.animate(withDuration: 0.15) { cursor.transform = CGAffineTransform(scaleX: 1.5, y: 1.15) }
    }

    /// Moves the floating cursor. Returns true when it is over another line now (for the tick).
    private func dragCursor(dx: CGFloat, dy: CGFloat) -> Bool {
        if cursorDragPoint == nil { beginCursorDrag() }
        guard var point = cursorDragPoint else { return false }
        let insets = textView.textContainerInset
        let padding = textView.textContainer.lineFragmentPadding
        let contentBottom = textView.layoutManager.usedRect(for: textView.textContainer).maxY + insets.top
        point.x = min(max(point.x + dx, insets.left + padding), textView.bounds.width - insets.right - padding)
        point.y = min(max(point.y + dy, insets.top), max(contentBottom - 1, insets.top + 1))
        cursorDragPoint = point
        floatingCursor?.center = point
        // Keep the floating cursor on screen: scroll when it reaches the top or bottom edge.
        let lineHeight = textView.font?.lineHeight ?? 20
        textView.scrollRectToVisible(CGRect(x: point.x, y: point.y - lineHeight, width: 1, height: lineHeight * 2), animated: false)
        let line = textView.line(atY: point.y, index: lineIndex)
        defer { cursorDragLine = line }
        return cursorDragLine.map { $0 != line } ?? false
    }

    private func endCursorDrag() {
        guard let point = cursorDragPoint else { return }
        cursorDragPoint = nil
        cursorDragLine = nil
        guard let position = textView.closestPosition(to: point) else { return restoreCursor() }
        textView.selectedTextRange = textView.textRange(from: position, to: position)
        let target = textView.caretRect(for: position)
        guard let cursor = floatingCursor else { return restoreCursor() }
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
            cursor.transform = .identity
            cursor.frame = target
        } completion: { [weak self] _ in
            self?.restoreCursor()
        }
    }

    private func restoreCursor() {
        floatingCursor?.removeFromSuperview()
        floatingCursor = nil
        textView.setCaretHidden(false)
    }

    /// VoiceOver: one line up or down, keeping the column.
    private func stepCursor(lines: Int) {
        guard let range = textView.selectedTextRange,
              let position = textView.position(from: range.end, in: lines > 0 ? .down : .up, offset: abs(lines))
        else { return }
        textView.selectedTextRange = textView.textRange(from: position, to: position)
        textView.scrollRectToVisible(textView.caretRect(for: position), animated: false)
    }

    // MARK: - Pinch to zoom

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pinchStartSize = font.pointSize
        case .changed:
            guard let start = pinchStartSize else { return }
            let size = FontSizeSteps.clamped((Double(start) * Double(recognizer.scale)).rounded())
            if size != Double(font.pointSize) { onFontSizeChange?(size) }
        default:
            pinchStartSize = nil
        }
    }
}
