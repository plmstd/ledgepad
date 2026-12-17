import UIKit

/// Drawn behind the text: rounded marks over exactly the part of each line that gets copied.
/// Used live while dragging over the line numbers and as a short flash after copying.
final class CopyHighlightView: UIView {
    weak var textView: EditorTextView?
    var color: UIColor = .label { didSet { setNeedsDisplay() } }

    private(set) var ranges: [NSRange] = []
    private var strength: CGFloat = 0.10
    private var fadeWork: DispatchWorkItem?

    /// Live preview (while dragging).
    func show(_ ranges: [NSRange]) {
        fadeWork?.cancel()
        layer.removeAllAnimations()
        alpha = 1
        strength = 0.10
        self.ranges = ranges
        setNeedsDisplay()
    }

    /// After copying: a stronger mark that fades out.
    func flash(_ ranges: [NSRange]) {
        show(ranges)
        strength = 0.18
        setNeedsDisplay()
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.45, animations: { self?.alpha = 0 }) { finished in
                guard finished, let self else { return }
                self.ranges = []
                self.alpha = 1
                self.setNeedsDisplay()
            }
        }
        fadeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55 * LineGutterView.feedbackScale, execute: work)
    }

    func clear() {
        fadeWork?.cancel()
        layer.removeAllAnimations()
        alpha = 1
        ranges = []
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let textView, !ranges.isEmpty else { return }
        color.withAlphaComponent(strength).setFill()
        let lineHeight = textView.font?.lineHeight ?? 18
        for range in ranges {
            for row in textView.rowRects(for: range) {
                // Text view coordinates → own coordinates (this view covers the visible area).
                var mark = row.offsetBy(dx: -frame.minX, dy: -frame.minY)
                mark.size.height = lineHeight
                mark = mark.insetBy(dx: -4, dy: -2)
                UIBezierPath(roundedRect: mark, cornerRadius: 5).fill()
            }
        }
    }
}
