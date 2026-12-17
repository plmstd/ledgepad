import SwiftUI

/// Tab bar on top, editor, status bar at the bottom. Close to the Mac window.
struct MainView: View {
    let environment: AppEnvironment

    var body: some View {
        @Bindable var ui = environment.ui
        let store = environment.store
        let _ = store.remoteRevision // text changed via iCloud: show it right away
        let settings = environment.settings
        let theme = settings.resolvedTheme
        let background = Color(EditorColors(theme: theme).background)
        let isMinimal = settings.look == .minimal
        // Minimal: the status bar only shows while text is selected (its counts are useful then).
        let showsStatusBar = !isMinimal || environment.editor.status.selection != nil

        VStack(spacing: 0) {
            TabBarView(
                store: store,
                sync: environment.sync,
                onNewTab: {
                    store.newTab()
                    environment.editor.focus()
                },
                onShowSettings: { ui.isSettingsPresented = true }
            )
            if !isMinimal {
                Divider()
            }
            EditorView(
                tabID: store.selectedTab?.id,
                content: store.selectedTab?.content ?? "",
                font: settings.editorFont,
                trimsCopiedLines: settings.trimCopiedLines,
                theme: theme,
                look: settings.look,
                bridge: environment.editor,
                onChange: { id, text in store.updateContent(of: id, to: text) },
                onFontSizeChange: { settings.setFontSize($0) }
            )
            .overlay(alignment: .bottom) {
                CopyToast(bridge: environment.editor)
            }
            if showsStatusBar {
                if !isMinimal {
                    Divider()
                }
                StatusBarView(bridge: environment.editor, background: background, fontSize: 12, height: 28)
            }
        }
        .background(background.ignoresSafeArea())
        .preferredColorScheme(theme.map { $0.isDark ? .dark : .light })
        .sheet(isPresented: $ui.isHistoryPresented) {
            HistoryView(store: store) { tab in
                store.restore(tab)
                ui.isHistoryPresented = false
            }
            .preferredColorScheme(theme.map { $0.isDark ? .dark : .light })
        }
        .sheet(isPresented: $ui.isSettingsPresented) {
            SettingsView(settings: settings, cloud: environment.cloudStatus, store: store, devices: environment.devices) { tab in
                store.restore(tab)
                ui.isSettingsPresented = false
            }
                .preferredColorScheme(theme.map { $0.isDark ? .dark : .light })
        }
    }
}

/// Short confirmation after copying ("Lines 3–5 copied"), fades out by itself.
private struct CopyToast: View {
    let bridge: EditorBridge
    @State private var visible: EditorBridge.CopyMessage?

    var body: some View {
        Group {
            if let visible {
                Label(text(for: visible.result), systemImage: symbol(for: visible.result))
                    .font(.subheadline.weight(.medium))
                    // Inverted, so it stands out from the page: dark on a light page, light on a dark one.
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.primary, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(.spring(duration: 0.3), value: visible)
        .allowsHitTesting(false)
        .onChange(of: bridge.lastCopy) { _, message in
            guard let message else { return }
            visible = message
            UIAccessibility.post(notification: .announcement, argument: text(for: message.result))
            Task {
                try? await Task.sleep(for: .seconds(1.6 * LineGutterView.feedbackScale))
                if visible == message { visible = nil }
            }
        }
    }

    private func text(for result: EditorCoordinator.CopyResult) -> String {
        switch result {
        case .nothing:
            String(localized: "Nothing to copy – the line is empty")
        case let .copied(lines) where lines.count == 1:
            String(localized: "Line \(lines.lowerBound + 1) copied")
        case let .copied(lines):
            String(localized: "Lines \(lines.lowerBound + 1)–\(lines.upperBound + 1) copied")
        }
    }

    private func symbol(for result: EditorCoordinator.CopyResult) -> String {
        result == .nothing ? "exclamationmark.circle" : "checkmark.circle.fill"
    }
}
