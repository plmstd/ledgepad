import UIKit

/// Line numbers next to the text. Touch handling for copying:
/// - tap a number: copies that line
/// - touch and hold, then drag over the numbers: marks several lines (with a live preview of
///   what gets copied), lifting the finger copies them. Dragging near the top or bottom edge scrolls.
///
/// Minimal look: no numbers. The column is the left margin (as wide as the editor makes it, the
/// marks sit right next to the text); tapping and dragging work the same.
final class LineGutterView: UIView {
    weak var textView: EditorTextView?

    var lineIndex = LineIndex("")
    var font: UIFont = .monospacedSystemFont(ofSize: 15, weight: .regular)
    var colors = EditorColors(theme: nil) { didSet { setNeedsDisplay() } }
    /// Line with the cursor (zero-based), drawn a bit stronger.
    var currentLine: Int? { didSet { if currentLine != oldValue { setNeedsDisplay() } } }

    /// Tap on a number.
    var onTapLine: ((Int) -> Void)?
    /// While dragging: the marked lines; `nil` when the drag was cancelled.
    var onDragChanged: ((ClosedRange<Int>?) -> Void)?
    /// Finger lifted after dragging.
    var onDragEnded: ((ClosedRange<Int>) -> Void)?

    #if DEBUG
    static var feedbackScale: Double { DemoContent.feedbackScale }
    #else
    static let feedbackScale: Double = 1
    #endif

    static let leadingPadding: CGFloat = 8
    static let trailingPadding: CGFloat = 8

    private(set) var width: CGFloat = 40
    /// Minimal look: no numbers, and this width (the left margin).
    private(set) var marginWidth: CGFloat?
    private var markedLines: ClosedRange<Int>?
    private var copiedLines: ClosedRange<Int>?
    private var copiedReset: DispatchWorkItem?

    private var dragAnchor: Int?
    private var dragLocation: CGPoint?
    private var autoScroll: CADisplayLink?
    private let selectionFeedback = UISelectionFeedbackGenerator()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        contentMode = .redraw
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
        hold.minimumPressDuration = 0.3
        tap.require(toFail: hold)
        addGestureRecognizer(tap)
        addGestureRecognizer(hold)
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Width for the current number of digits (at least two). Returns `true` if it changed.
    @discardableResult
    func updateWidth() -> Bool {
        let newWidth: CGFloat
        if let marginWidth {
            newWidth = marginWidth
        } else {
            let digits = max(2, String(lineIndex.lineCount).count)
            let digitWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
            newWidth = ceil(CGFloat(digits) * digitWidth + Self.leadingPadding + Self.trailingPadding)
        }
        guard newWidth != width else { return false }
        width = newWidth
        return true
    }

    /// `nil`: line numbers (editor look). A width: minimal look with that left margin.
    func setMarginWidth(_ margin: CGFloat?) {
        let changed = (margin == nil) != (marginWidth == nil)
        marginWidth = margin
        updateWidth()
        if changed { setNeedsDisplay() }
    }

    /// Width of the column the marks use in the minimal look (also the smallest margin).
    var minimalColumnWidth: CGFloat { ceil(iconPointSize + 6) }

    private var iconPointSize: CGFloat { max(10, (font.pointSize * 0.8).rounded()) }

    /// Horizontal extent of the marks: the whole column with numbers, a slim column right next to the
    /// text without.
    private var markColumn: (minX: CGFloat, maxX: CGFloat) {
        guard marginWidth != nil else { return (3, width - 3) }
        return (width - minimalColumnWidth + 1, width - 1)
    }

    func showCopied(_ lines: ClosedRange<Int>) {
        copiedReset?.cancel()
        copiedLines = lines
        markedLines = nil
        setNeedsDisplay()
        let work = DispatchWorkItem { [weak self] in
            self?.copiedLines = nil
            self?.setNeedsDisplay()
        }
        copiedReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 * Self.feedbackScale, execute: work)
    }

    // MARK: - Drawing

    override func draw(_ rect: CGRect) {
        guard let textView else { return }
        colors.background.setFill()
        UIRectFill(bounds)

        let column = markColumn
        let centerX = marginWidth == nil ? (Self.leadingPadding + width - Self.trailingPadding) / 2 : (column.minX + column.maxX) / 2
        let marked = markedLines ?? copiedLines
        textView.enumerateVisibleLineStarts(index: lineIndex) { line, row in
            let top = row.minY - frame.minY // text view → own coordinates
            if let marked, marked.contains(line) {
                let pill = CGRect(x: column.minX, y: top - 2, width: column.maxX - column.minX, height: font.lineHeight + 4)
                colors.text.withAlphaComponent(markedLines != nil ? 0.10 : 0.16).setFill()
                UIBezierPath(roundedRect: pill, cornerRadius: 5).fill()
            }
            if let copiedLines, line == copiedLines.lowerBound {
                drawCheckmark(centerX: centerX, top: top)
                return
            }
            guard marginWidth == nil else { return }
            let isStrong = line == currentLine || (marked?.contains(line) ?? false)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: isStrong ? colors.currentLineNumber : colors.lineNumber,
            ]
            let number = String(line + 1) as NSString
            let size = number.size(withAttributes: attributes)
            number.draw(at: CGPoint(x: centerX - size.width / 2, y: top), withAttributes: attributes)
        }
    }

    private func drawCheckmark(centerX: CGFloat, top: CGFloat) {
        let configuration = UIImage.SymbolConfiguration(pointSize: iconPointSize, weight: .semibold)
        guard let image = UIImage(systemName: "checkmark", withConfiguration: configuration)?
            .withTintColor(colors.text, renderingMode: .alwaysOriginal) else { return }
        let origin = CGPoint(x: centerX - image.size.width / 2, y: top + (font.lineHeight - image.size.height) / 2)
        image.draw(at: origin)
    }

    // MARK: - Touches

    private func line(at point: CGPoint) -> Int? {
        guard let textView else { return nil }
        return textView.line(atY: point.y + frame.minY, index: lineIndex)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard let line = line(at: recognizer.location(in: self)) else { return }
        onTapLine?(line)
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            guard let line = line(at: location) else { return }
            dragAnchor = line
            dragLocation = location
            selectionFeedback.prepare()
            selectionFeedback.selectionChanged()
            mark(line...line)
            startAutoScroll()
        case .changed:
            dragLocation = location
            updateDrag()
        case .ended:
            stopAutoScroll()
            if let marked = markedLines { onDragEnded?(marked) }
            markedLines = nil
            dragAnchor = nil
        default:
            stopAutoScroll()
            markedLines = nil
            dragAnchor = nil
            onDragChanged?(nil)
            setNeedsDisplay()
        }
    }

    private func updateDrag() {
        guard let anchor = dragAnchor, let location = dragLocation, let line = line(at: location) else { return }
        mark(min(anchor, line)...max(anchor, line))
    }

    #if DEBUG
    /// `-LedgepadDebugMarkLines "first,last"` (1-based): shows the drag state for screenshots.
    func debugMark(_ lines: ClosedRange<Int>) { mark(lines) }
    #endif

    private func mark(_ lines: ClosedRange<Int>) {
        guard lines != markedLines else { return }
        if markedLines != nil { selectionFeedback.selectionChanged() }
        markedLines = lines
        onDragChanged?(lines)
        setNeedsDisplay()
    }

    // MARK: - Auto-scroll while dragging near the edges

    private func startAutoScroll() {
        stopAutoScroll()
        let link = CADisplayLink(target: self, selector: #selector(autoScrollTick))
        link.add(to: .main, forMode: .common)
        autoScroll = link
    }

    private func stopAutoScroll() {
        autoScroll?.invalidate()
        autoScroll = nil
    }

    @objc private func autoScrollTick() {
        guard let textView, let location = dragLocation else { return }
        let edge: CGFloat = 48
        var speed: CGFloat = 0
        if location.y < edge {
            speed = -(edge - location.y) / edge * 14
        } else if location.y > bounds.height - edge {
            speed = (location.y - (bounds.height - edge)) / edge * 14
        }
        guard speed != 0 else { return }
        let maxOffset = max(textView.contentSize.height + textView.adjustedContentInset.bottom - textView.bounds.height,
                            -textView.adjustedContentInset.top)
        let current = textView.contentOffset.y
        let target = min(max(current + speed, -textView.adjustedContentInset.top), maxOffset)
        guard target != current else { return }
        textView.contentOffset.y = target
        updateDrag()
    }
}
