#if canImport(AppKit)
import AppKit
typealias PlatformFont = NSFont
#else
import UIKit
typealias PlatformFont = UIFont
#endif
import Observation

/// How much of an editor the app looks like.
enum EditorLook: String, CaseIterable, Sendable {
    /// Calm: no line numbers (Mac: the copy button appears on hover in the left margin; iPhone/iPad:
    /// tap the margin), no dividers, the status bar only on demand, text column centered.
    case minimal
    /// Line numbers, status bar with line / column and counts, bar buttons always visible.
    case editor
}

/// User preferences (per device), persisted in `UserDefaults`. Shared by the Mac and the iOS app.
@MainActor
@Observable
final class AppSettings {
    /// Font family used when nothing was chosen yet (available on macOS and iOS).
    static let defaultFontFamily = "Menlo"
    /// Empty family name = the system's monospaced font (SF Mono).
    static let systemFontFamily = ""
    /// The system's regular font (SF Pro). Names starting with a dot are not real family names.
    static let proportionalFontFamily = ".SystemProportional"
    /// The system's serif font (New York).
    static let serifFontFamily = ".SystemSerif"

    private enum Key {
        static let fontFamily = "EditorFontFamily"
        static let fontSize = "EditorFontSize"
        static let isPinned = "WindowIsPinned"
        static let trimCopiedLines = "TrimCopiedLines"
        static let themeID = "EditorThemeID"
        static let customTheme = "EditorCustomTheme"
        static let look = "EditorLook"
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Called whenever `isPinned` changes (the window controller applies the window level).
    @ObservationIgnored var onPinnedChange: ((Bool) -> Void)?
    /// Called whenever the skin changes (the window controller applies appearance and background).
    @ObservationIgnored var onThemeChange: (() -> Void)?

    private(set) var fontFamily: String
    private(set) var fontSize: Double
    private(set) var isPinned: Bool
    /// Copy button / ⌘⇧C leave out spaces and tabs at the start and end of the line. Default: on.
    private(set) var trimCopiedLines: Bool
    /// Selected skin: `EditorTheme.systemID`, a preset id or `EditorTheme.customID`.
    private(set) var themeID: String
    /// The user's own skin, once a color was changed.
    private(set) var customTheme: EditorTheme?
    /// Minimal or editor look.
    private(set) var look: EditorLook

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        fontFamily = defaults.string(forKey: Key.fontFamily) ?? Self.defaultFontFamily
        let storedSize = defaults.double(forKey: Key.fontSize)
        fontSize = storedSize > 0 ? FontSizeSteps.clamped(storedSize) : FontSizeSteps.defaultSize
        isPinned = defaults.bool(forKey: Key.isPinned)
        trimCopiedLines = defaults.object(forKey: Key.trimCopiedLines) == nil ? true : defaults.bool(forKey: Key.trimCopiedLines)
        customTheme = defaults.data(forKey: Key.customTheme).flatMap { try? JSONDecoder().decode(EditorTheme.self, from: $0) }
        themeID = defaults.string(forKey: Key.themeID) ?? EditorTheme.systemID

        if let stored = defaults.string(forKey: Key.look).flatMap(EditorLook.init(rawValue:)) {
            look = stored
        } else {
            // Decided once: new installs start minimal with the regular system font, installs from
            // before this setting existed keep the editor look they know.
            let knownKeys = [Key.fontFamily, Key.fontSize, Key.isPinned, Key.trimCopiedLines, Key.themeID, "LiveSyncDeviceID"]
            let isNewInstall = !knownKeys.contains { defaults.object(forKey: $0) != nil }
            look = isNewInstall ? .minimal : .editor
            defaults.set(look.rawValue, forKey: Key.look)
            if isNewInstall {
                fontFamily = Self.proportionalFontFamily
                defaults.set(fontFamily, forKey: Key.fontFamily)
            }
        }
    }

    // MARK: - Font

    var editorFont: PlatformFont {
        Self.font(family: fontFamily, size: fontSize)
    }

    static func font(family: String, size: Double) -> PlatformFont {
        let size = CGFloat(size)
        #if canImport(AppKit)
        switch family {
        case proportionalFontFamily:
            return .systemFont(ofSize: size)
        case serifFontFamily:
            let system = NSFont.systemFont(ofSize: size)
            return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        default:
            break
        }
        if !family.isEmpty,
           let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
            return font
        }
        #else
        switch family {
        case proportionalFontFamily:
            return .systemFont(ofSize: size)
        case serifFontFamily:
            let system = UIFont.systemFont(ofSize: size)
            return system.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? system
        default:
            break
        }
        if !family.isEmpty, UIFont.familyNames.contains(family) {
            let descriptor = UIFontDescriptor(fontAttributes: [.family: family])
            return UIFont(descriptor: descriptor, size: size)
        }
        #endif
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func setFontFamily(_ family: String) {
        fontFamily = family
        defaults.set(family, forKey: Key.fontFamily)
    }

    func setFontSize(_ size: Double) {
        fontSize = FontSizeSteps.clamped(size)
        defaults.set(fontSize, forKey: Key.fontSize)
    }

    func zoomIn() { setFontSize(FontSizeSteps.larger(than: fontSize)) }
    func zoomOut() { setFontSize(FontSizeSteps.smaller(than: fontSize)) }
    func resetZoom() { setFontSize(FontSizeSteps.defaultSize) }

    /// Installed monospaced font families, sorted by name.
    static let monospacedFontFamilies: [String] = {
        #if canImport(AppKit)
        let manager = NSFontManager.shared
        return manager.availableFontFamilies.filter { family in
            guard let member = manager.availableMembers(ofFontFamily: family)?.first,
                  let name = member.first as? String,
                  let font = NSFont(name: name, size: 12)
            else { return false }
            return font.isFixedPitch || font.fontDescriptor.symbolicTraits.contains(.monoSpace)
        }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        #else
        return UIFont.familyNames.filter { family in
            guard let name = UIFont.fontNames(forFamilyName: family).first,
                  let font = UIFont(name: name, size: 12) else { return false }
            return font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace)
        }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        #endif
    }()

    func setLook(_ look: EditorLook) {
        guard look != self.look else { return }
        self.look = look
        defaults.set(look.rawValue, forKey: Key.look)
    }

    func setTrimCopiedLines(_ trim: Bool) {
        trimCopiedLines = trim
        defaults.set(trim, forKey: Key.trimCopiedLines)
    }

    // MARK: - Skin

    /// Fixed colors of the selected skin; `nil` = follow macOS (System skin).
    var resolvedTheme: EditorTheme? {
        switch themeID {
        case EditorTheme.systemID: nil
        case EditorTheme.customID: customTheme
        default: EditorTheme.preset(id: themeID)
        }
    }

    func selectTheme(_ id: String) {
        guard id != themeID else { return }
        themeID = id
        defaults.set(id, forKey: Key.themeID)
        onThemeChange?()
    }

    /// Changing a color turns the current skin into the user's own ("Custom") skin.
    func setColor(_ color: RGBColor, for role: EditorTheme.ColorRole) {
        var theme = resolvedTheme ?? EditorColors.systemSnapshot()
        theme.id = EditorTheme.customID
        theme[role] = color
        customTheme = theme
        if let data = try? JSONEncoder().encode(theme) { defaults.set(data, forKey: Key.customTheme) }
        themeID = EditorTheme.customID
        defaults.set(themeID, forKey: Key.themeID)
        onThemeChange?()
    }

    // MARK: - Window

    func setPinned(_ pinned: Bool) {
        guard pinned != isPinned else { return }
        isPinned = pinned
        defaults.set(pinned, forKey: Key.isPinned)
        onPinnedChange?(pinned)
    }

    func togglePinned() { setPinned(!isPinned) }
}
