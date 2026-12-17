import CoreGraphics

/// Moves a window frame to another screen while keeping its size and relative position.
enum WindowPlacement {
    /// The screen (visible frame) a window frame belongs to: the one with the largest overlap.
    static func screenIndex(for frame: CGRect, in screens: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (index, screen) in screens.enumerated() {
            let overlap = screen.intersection(frame)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }

    /// Frame on `target` that keeps the window size (shrunk if the screen is smaller)
    /// and the same relative position as on `source`. Without a source screen it is centered.
    static func frame(_ frame: CGRect, from source: CGRect?, to target: CGRect) -> CGRect {
        let size = CGSize(width: min(frame.width, target.width), height: min(frame.height, target.height))

        func position(_ value: CGFloat, sourceMin: CGFloat, sourceFree: CGFloat, targetMin: CGFloat, targetFree: CGFloat) -> CGFloat {
            guard sourceFree > 0 else { return targetMin + targetFree / 2 }
            let fraction = min(max((value - sourceMin) / sourceFree, 0), 1)
            return targetMin + fraction * targetFree
        }

        let targetFreeX = target.width - size.width
        let targetFreeY = target.height - size.height
        guard let source else {
            return CGRect(
                x: (target.minX + targetFreeX / 2).rounded(),
                y: (target.minY + targetFreeY / 2).rounded(),
                width: size.width,
                height: size.height
            )
        }

        let x = position(frame.minX, sourceMin: source.minX, sourceFree: source.width - frame.width, targetMin: target.minX, targetFree: targetFreeX)
        let y = position(frame.minY, sourceMin: source.minY, sourceFree: source.height - frame.height, targetMin: target.minY, targetFree: targetFreeY)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }
}
