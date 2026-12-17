import Foundation

/// An sRGB color stored as components in 0…1 (platform-free, `Codable` for the settings).
struct RGBColor: Equatable, Hashable, Codable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
    }

    /// `0xRRGGBB`
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// "#RRGGBB" or "RRGGBB".
    init?(hexString: String) {
        var text = hexString.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(hex: value)
    }

    var hexString: String {
        String(format: "#%02X%02X%02X", Self.byte(red), Self.byte(green), Self.byte(blue))
    }

    /// Relative luminance (WCAG), 0 = black … 1 = white.
    var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// Linear blend: `amount` 0 = self, 1 = `other`.
    func mixed(with other: RGBColor, amount: Double) -> RGBColor {
        let t = Self.clamp(amount)
        return RGBColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t
        )
    }

    private static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
    private static func byte(_ value: Double) -> Int { Int((clamp(value) * 255).rounded()) }
}

/// Colors of the editor window ("skin"). The window chrome (tab bar, status bar, find bar) follows
/// `isDark`, so a dark skin gives the whole window a dark look.
struct EditorTheme: Equatable, Codable, Sendable, Identifiable {
    var id: String
    var background: RGBColor
    var text: RGBColor
    var lineNumber: RGBColor
    var selection: RGBColor
    var cursor: RGBColor

    /// The colors users can change in Settings.
    enum ColorRole: String, CaseIterable, Sendable {
        case background, text, lineNumber, selection, cursor
    }

    subscript(role: ColorRole) -> RGBColor {
        get {
            switch role {
            case .background: background
            case .text: text
            case .lineNumber: lineNumber
            case .selection: selection
            case .cursor: cursor
            }
        }
        set {
            switch role {
            case .background: background = newValue
            case .text: text = newValue
            case .lineNumber: lineNumber = newValue
            case .selection: selection = newValue
            case .cursor: cursor = newValue
            }
        }
    }

    /// Dark window chrome for dark backgrounds.
    var isDark: Bool { background.luminance < 0.25 }

    /// The line number of the line with the cursor: between line numbers and text.
    var currentLineNumber: RGBColor { lineNumber.mixed(with: text, amount: 0.5) }

    /// Id of the "follow macOS" skin (dynamic system colors, no fixed values).
    static let systemID = "system"
    /// Id of the user's own skin (created when a color is changed).
    static let customID = "custom"

    static let light = EditorTheme(
        id: "light",
        background: RGBColor(hex: 0xFFFFFF), text: RGBColor(hex: 0x1D1D1F), lineNumber: RGBColor(hex: 0xA6A6AB),
        selection: RGBColor(hex: 0xB8D6FB), cursor: RGBColor(hex: 0x0A6CFF)
    )
    static let paper = EditorTheme(
        id: "paper",
        background: RGBColor(hex: 0xFBF7EE), text: RGBColor(hex: 0x3A3833), lineNumber: RGBColor(hex: 0xB3AC9F),
        selection: RGBColor(hex: 0xEADFC4), cursor: RGBColor(hex: 0xC2560C)
    )
    static let dark = EditorTheme(
        id: "dark",
        background: RGBColor(hex: 0x1F1F22), text: RGBColor(hex: 0xE3E3E6), lineNumber: RGBColor(hex: 0x6C6C72),
        selection: RGBColor(hex: 0x3A4B63), cursor: RGBColor(hex: 0x5AA0FF)
    )
    /// Blue-grey dark skin.
    static let slate = EditorTheme(
        id: "slate",
        background: RGBColor(hex: 0x303841), text: RGBColor(hex: 0xD8DEE9), lineNumber: RGBColor(hex: 0x7A8593),
        selection: RGBColor(hex: 0x4E5A65), cursor: RGBColor(hex: 0xF9AE58)
    )
    static let midnight = EditorTheme(
        id: "midnight",
        background: RGBColor(hex: 0x0E1014), text: RGBColor(hex: 0xC9D1D9), lineNumber: RGBColor(hex: 0x4A515E),
        selection: RGBColor(hex: 0x27313F), cursor: RGBColor(hex: 0xE5C07B)
    )

    /// Built-in skins with fixed colors, in display order (after "System").
    static let presets: [EditorTheme] = [light, paper, dark, slate, midnight]

    static func preset(id: String) -> EditorTheme? {
        presets.first { $0.id == id }
    }
}
