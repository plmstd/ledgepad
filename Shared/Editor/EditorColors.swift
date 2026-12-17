#if canImport(AppKit)
import AppKit
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformColor = UIColor
#endif

/// Platform colors of a skin. `nil` theme = System skin: dynamic colors that follow light/dark mode.
struct EditorColors {
    let background: PlatformColor
    let text: PlatformColor
    let lineNumber: PlatformColor
    let currentLineNumber: PlatformColor
    let selection: PlatformColor
    let cursor: PlatformColor
    /// Dark or light chrome for a fixed skin; `nil` = follow the system.
    let prefersDark: Bool?

    init(theme: EditorTheme?) {
        guard let theme else {
            #if canImport(AppKit)
            background = .textBackgroundColor
            text = .textColor
            lineNumber = .tertiaryLabelColor
            currentLineNumber = .secondaryLabelColor
            selection = .selectedTextBackgroundColor
            cursor = .controlAccentColor
            #else
            background = .systemBackground
            text = .label
            lineNumber = .tertiaryLabel
            currentLineNumber = .secondaryLabel
            selection = .tintColor.withAlphaComponent(0.25)
            cursor = .tintColor
            #endif
            prefersDark = nil
            return
        }
        background = PlatformColor(theme.background)
        text = PlatformColor(theme.text)
        lineNumber = PlatformColor(theme.lineNumber)
        currentLineNumber = PlatformColor(theme.currentLineNumber)
        selection = PlatformColor(theme.selection)
        cursor = PlatformColor(theme.cursor)
        prefersDark = theme.isDark
    }

    #if canImport(AppKit)
    /// Window appearance for the chrome; `nil` = follow macOS.
    var appearance: NSAppearance? {
        prefersDark.flatMap { NSAppearance(named: $0 ? .darkAqua : .aqua) }
    }
    #endif

    /// The System skin's current colors as fixed values (starting point when the user customizes it).
    @MainActor
    static func systemSnapshot() -> EditorTheme {
        var theme = EditorTheme.light
        let capture = {
            let colors = EditorColors(theme: nil)
            let background = colors.background.rgbColor(over: nil) ?? EditorTheme.light.background
            theme = EditorTheme(
                id: EditorTheme.customID,
                background: background,
                text: colors.text.rgbColor(over: background) ?? EditorTheme.light.text,
                lineNumber: colors.lineNumber.rgbColor(over: background) ?? EditorTheme.light.lineNumber,
                selection: colors.selection.rgbColor(over: background) ?? EditorTheme.light.selection,
                cursor: colors.cursor.rgbColor(over: background) ?? EditorTheme.light.cursor
            )
        }
        #if canImport(AppKit)
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance(capture)
        #else
        UITraitCollection.current.performAsCurrent(capture)
        #endif
        return theme
    }
}

extension PlatformColor {
    convenience init(_ color: RGBColor) {
        #if canImport(AppKit)
        self.init(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
        #else
        self.init(red: color.red, green: color.green, blue: color.blue, alpha: 1)
        #endif
    }

    /// sRGB components (resolved in the current appearance); a translucent color is
    /// flattened over `background`.
    func rgbColor(over background: RGBColor?) -> RGBColor? {
        #if canImport(AppKit)
        guard let srgb = usingColorSpace(.sRGB) else { return nil }
        let (red, green, blue, alpha) = (srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent)
        #else
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        guard resolvedColor(with: .current).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        #endif
        let color = RGBColor(red: red, green: green, blue: blue)
        guard let background, alpha < 1 else { return color }
        return background.mixed(with: color, amount: alpha)
    }
}
