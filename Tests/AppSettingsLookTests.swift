import Foundation
import Testing

@MainActor
@Suite("Look setting")
struct AppSettingsLookTests {
    private func freshDefaults() -> UserDefaults {
        let name = "LookTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func newInstallStartsMinimalWithSystemFont() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.look == .minimal)
        #expect(settings.fontFamily == AppSettings.proportionalFontFamily)
        // Decided once: a later launch keeps it.
        #expect(AppSettings(defaults: defaults).look == .minimal)
    }

    @Test func existingInstallKeepsEditorLookAndFont() {
        let defaults = freshDefaults()
        defaults.set(EditorTheme.systemID, forKey: "EditorThemeID")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.look == .editor)
        #expect(settings.fontFamily == AppSettings.defaultFontFamily)
    }

    @Test func lookIsStored() {
        let defaults = freshDefaults()
        AppSettings(defaults: defaults).setLook(.editor)
        #expect(AppSettings(defaults: defaults).look == .editor)
    }

    @Test func systemFontChoicesResolve() {
        #expect(!AppSettings.font(family: AppSettings.proportionalFontFamily, size: 13).isFixedPitch)
        #expect(AppSettings.font(family: AppSettings.serifFontFamily, size: 13).pointSize == 13)
    }
}
