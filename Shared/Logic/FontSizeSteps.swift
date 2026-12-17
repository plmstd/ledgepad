import Foundation

/// Editor font size steps for ⌘+ / ⌘− (whole points within a fixed range).
enum FontSizeSteps {
    static let range: ClosedRange<Double> = 9...40
    static let defaultSize: Double = 15

    static func clamped(_ size: Double) -> Double {
        min(max(size.rounded(), range.lowerBound), range.upperBound)
    }

    static func larger(than size: Double) -> Double {
        clamped(size.rounded(.down) + 1)
    }

    static func smaller(than size: Double) -> Double {
        clamped(size.rounded(.up) - 1)
    }
}
