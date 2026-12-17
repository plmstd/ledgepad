import SwiftUI

/// Switcher at the bottom between the notes (tabs) and the files.
struct RootView: View {
    let environment: AppEnvironment

    var body: some View {
        @Bindable var ui = environment.ui
        let theme = environment.settings.resolvedTheme

        TabView(selection: $ui.section) {
            Tab("Notes", systemImage: "text.alignleft", value: AppSection.notes) {
                MainView(environment: environment)
            }
            Tab("Files", systemImage: "photo.on.rectangle.angled", value: AppSection.files) {
                FilesView(environment: environment)
            }
        }
        .preferredColorScheme(theme.map { $0.isDark ? .dark : .light })
    }
}
