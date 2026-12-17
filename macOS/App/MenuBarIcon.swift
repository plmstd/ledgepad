import AppKit

/// The app icon's shape (two upright bars grown into a foot, one more line below: an "L" that is
/// also a block of text), drawn for the menu bar. Proportions are adjusted for 16 points, so the gaps
/// stay visible. A template image: macOS colors it for light and dark menu bars.
enum MenuBarIcon {
    static func image() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            let height: CGFloat = 14, width: CGFloat = 13 // edges on the 2x pixel grid
            let bar: CGFloat = 3, gap: CGFloat = 1.5
            let left = (size.width - width) / 2, top = (size.height - height) / 2
            let footTop = top + height - 2 * bar - gap
            let shapes = [
                NSRect(x: left, y: top, width: bar, height: footTop + bar - top),
                NSRect(x: left + bar + gap, y: top, width: bar, height: footTop + bar - top),
                NSRect(x: left, y: footTop, width: width, height: bar),
                NSRect(x: left, y: top + height - bar, width: width, height: bar),
            ]
            NSColor.black.setFill()
            for rect in shapes {
                NSBezierPath(roundedRect: rect, xRadius: bar / 2, yRadius: bar / 2).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Ledgepad"
        return image
    }
}
