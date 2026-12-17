import UIKit

/// Bar above the keyboard, like the one in Notes: one capsule across the width, a little apart from
/// the keyboard, with evenly spaced controls. Liquid Glass on iOS 26, a blurred material before.
/// The trailing control (hide keyboard) stays fixed at the right; if the others don't fit, they
/// scroll sideways.
final class KeyboardBarView: UIView {
    private static let barHeight: CGFloat = 48
    private static let sideInset: CGFloat = 8
    /// Space between the bar and the keyboard, and above the bar.
    private static let bottomGap: CGFloat = 8
    private static let topGap: CGFloat = 4
    /// Space from the capsule's ends to the first and last control.
    private static let edgeInset: CGFloat = 10
    /// Least space between controls (about 70 pt from symbol to symbol, like the bar in Notes);
    /// when the bar is wider, the space grows evenly.
    private static let minSpacing: CGFloat = 30

    init(controls: [UIView], trailing: UIView) {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.topGap + Self.barHeight + Self.bottomGap))
        autoresizingMask = .flexibleWidth
        backgroundColor = .clear

        let background: UIVisualEffectView
        if #available(iOS 26.0, *) {
            background = UIVisualEffectView(effect: UIGlassEffect())
            background.cornerConfiguration = .capsule()
        } else {
            background = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
            background.layer.cornerRadius = Self.barHeight / 2
            background.layer.cornerCurve = .continuous
        }
        background.clipsToBounds = true
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)

        let scrollView = BarScrollView()
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.delaysContentTouches = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        background.contentView.addSubview(scrollView)

        // The empty view at the end gets the same space before it as the gaps between controls,
        // so the last scrolling control is as far from the fixed one as the controls are apart.
        let endSpacer = UIView()
        endSpacer.translatesAutoresizingMaskIntoConstraints = false
        endSpacer.widthAnchor.constraint(equalToConstant: 0).isActive = true
        let stack = UIStackView(arrangedSubviews: controls + [endSpacer])
        stack.axis = .horizontal
        stack.distribution = .equalSpacing
        stack.alignment = .center
        stack.spacing = Self.minSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        trailing.translatesAutoresizingMaskIntoConstraints = false
        background.contentView.addSubview(trailing)

        // As wide as the visible area when everything fits (space spread evenly), wider when not.
        let fillWidth = stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -Self.edgeInset)
        fillWidth.priority = .defaultLow

        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset),
            background.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideInset),
            background.topAnchor.constraint(equalTo: topAnchor, constant: Self.topGap),
            background.heightAnchor.constraint(equalToConstant: Self.barHeight),

            scrollView.leadingAnchor.constraint(equalTo: background.contentView.leadingAnchor),
            scrollView.topAnchor.constraint(equalTo: background.contentView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: background.contentView.bottomAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailing.leadingAnchor),

            trailing.trailingAnchor.constraint(equalTo: background.contentView.trailingAnchor, constant: -Self.edgeInset),
            trailing.centerYAnchor.constraint(equalTo: background.contentView.centerYAnchor),

            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: Self.edgeInset),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            fillWidth,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.topGap + Self.barHeight + Self.bottomGap)
    }

    static let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)

    static func button(symbol: String, label: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.preferredSymbolConfigurationForImage = symbolConfiguration
        configuration.baseForegroundColor = .label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label
        button.largeContentTitle = label
        button.showsLargeContentViewer = true
        button.addInteraction(UILargeContentViewerInteraction())
        return button
    }
}

/// Touch and drag on it to move the cursor freely, like a trackpad: a floating cursor follows the
/// finger in both directions, and on release the cursor is put at the character nearest to it.
/// A fast drag moves further per point, a slow one is precise.
final class CursorPadView: UIView {
    /// A drag starts / ends.
    var onBegin: (() -> Void)?
    var onEnd: (() -> Void)?
    /// The finger moved; the distance already includes the speed-up, in text points.
    var onMove: ((_ dx: CGFloat, _ dy: CGFloat) -> Void)?
    /// VoiceOver: move by a line (positive is down).
    var onStepLine: ((_ lines: Int) -> Void)?

    private let imageView = UIImageView(image: UIImage(systemName: "arrow.up.and.down.and.arrow.left.and.right",
                                                       withConfiguration: KeyboardBarView.symbolConfiguration))
    private let highlight = UIView()
    private let feedback = UISelectionFeedbackGenerator()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        highlight.backgroundColor = UIColor.label.withAlphaComponent(0.12)
        highlight.layer.cornerRadius = 20
        highlight.alpha = 0
        highlight.isUserInteractionEnabled = false
        imageView.tintColor = .label
        imageView.contentMode = .center
        for view in [highlight, imageView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.topAnchor.constraint(equalTo: topAnchor),
                view.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 40),
            heightAnchor.constraint(equalToConstant: 40),
        ])
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        let label = String(localized: "Move Cursor")
        isAccessibilityElement = true
        accessibilityLabel = label
        accessibilityHint = String(localized: "Drag up, down or sideways to move the cursor.")
        accessibilityTraits = .adjustable
        showsLargeContentViewer = true
        largeContentTitle = label
        largeContentImage = imageView.image
        addInteraction(UILargeContentViewerInteraction())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func accessibilityIncrement() { onStepLine?(1) }
    override func accessibilityDecrement() { onStepLine?(-1) }

    /// Called by the editor when the floating cursor reached another line during a drag.
    func tick() { feedback.selectionChanged() }

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            feedback.prepare()
            onBegin?()
            UIView.animate(withDuration: 0.12) { self.highlight.alpha = 1 }
        case .changed:
            let delta = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            let velocity = gesture.velocity(in: self)
            let gain = Self.gain(speed: hypot(velocity.x, velocity.y))
            onMove?(delta.x * gain, delta.y * gain)
        default:
            onEnd?()
            UIView.animate(withDuration: 0.2) { self.highlight.alpha = 0 }
        }
    }

    /// Text points per finger point: 1.2 when slow (precise), up to 4 when fast.
    private static func gain(speed: CGFloat) -> CGFloat {
        let factor = min(max((speed - 100) / 1400, 0), 1) // 0 at ≤100 pt/s, 1 at ≥1500 pt/s
        return 1.2 + 2.8 * factor
    }
}

/// Scrolls the bar's controls sideways, but not when the drag starts on the cursor controller,
/// which needs the drag itself.
private final class BarScrollView: UIScrollView {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            var view = hitTest(gestureRecognizer.location(in: self), with: nil)
            while let current = view, current !== self {
                if current is CursorPadView { return false }
                view = current.superview
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// Buttons still let the bar scroll when the finger moves.
    override func touchesShouldCancel(in view: UIView) -> Bool {
        view is UIControl ? true : super.touchesShouldCancel(in: view)
    }
}
