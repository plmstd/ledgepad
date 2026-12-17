import SwiftUI

/// Root view of the main window: slim tab bar in the title bar area + editor.
/// In the minimal look there are no dividers, and the status bar only shows while the mouse is near
/// the bottom edge.
struct MainView: View {
    let environment: AppEnvironment

    @State private var editorHeight: CGFloat = 0
    @State private var showsStatus = false
    /// Distance from the bottom edge at which the status bar of the minimal look appears.
    private let statusRevealHeight: CGFloat = 40
    private let statusHeight: CGFloat = 28
    private let statusPadding: CGFloat = 16

    var body: some View {
        @Bindable var ui = environment.ui
        let store = environment.store
        let _ = store.remoteRevision // text changed via iCloud: show it right away
        let settings = environment.settings
        let isMinimal = settings.look == .minimal
        let statusBackground = Color(nsColor: EditorColors(theme: settings.resolvedTheme).background)

        GeometryReader { proxy in
            VStack(spacing: 0) {
                TabBarView(
                    store: store,
                    onSelect: { id in
                        store.select(id)
                        refocusEditor()
                    },
                    onClose: { tab in
                        store.closeTab(tab)
                        refocusEditor()
                    },
                    onNewTab: {
                        store.newTab()
                        refocusEditor()
                    },
                    onShowHistory: { ui.isHistoryPresented = true },
                    section: ui.section,
                    onAddFiles: { ui.isChoosingFiles = true },
                    sync: environment.sync,
                    isPinned: settings.isPinned,
                    onTogglePin: { settings.togglePinned() },
                    showsButtonsOnHover: isMinimal
                )
                .frame(height: max(proxy.safeAreaInsets.top, 30))

                if !isMinimal {
                    Divider()
                }

                // The editor stays in place while Files is shown, so its undo, scroll position and
                // selection survive the switch.
                ZStack {
                    editorAndStatus(isMinimal: isMinimal, statusBackground: statusBackground)
                        .opacity(ui.section == .notes ? 1 : 0)
                        .allowsHitTesting(ui.section == .notes)
                        .accessibilityHidden(ui.section != .notes)

                    if ui.section == .files {
                        FilesGridView(environment: environment, background: statusBackground)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    SectionSwitch(section: ui.section) { section in
                        ui.section = section
                        if section == .notes { refocusEditor() } else { ui.filesFocusRequest += 1 }
                    }
                }
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .frame(
            minWidth: MainWindowController.minimumContentSize.width,
            minHeight: MainWindowController.minimumContentSize.height
        )
        .sheet(isPresented: $ui.isHistoryPresented, onDismiss: refocusEditor) {
            HistoryView(store: store) { tab in
                store.restore(tab)
                ui.isHistoryPresented = false
            }
        }
    }

    @ViewBuilder
    private func editorAndStatus(isMinimal: Bool, statusBackground: Color) -> some View {
        let store = environment.store
        let settings = environment.settings
        VStack(spacing: 0) {
            EditorView(
                tabID: store.selectedTab?.id,
                content: store.selectedTab?.content ?? "",
                font: settings.editorFont,
                trimsCopiedLines: settings.trimCopiedLines,
                theme: settings.resolvedTheme,
                look: settings.look,
                bridge: environment.editor,
                isVisible: environment.ui.section == .notes,
                onChange: { id, text in store.updateContent(of: id, to: text) }
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { editorHeight = $0 }
            .onContinuousHover { phase in
                guard isMinimal else { return }
                let near: Bool
                switch phase {
                case .active(let location): near = location.y > editorHeight - statusRevealHeight
                case .ended: near = false
                }
                if near != showsStatus {
                    withAnimation(.easeOut(duration: 0.2)) { showsStatus = near }
                }
            }
            .overlay(alignment: .bottom) {
                if isMinimal {
                    StatusBarView(bridge: environment.editor, background: statusBackground,
                                  height: statusHeight, horizontalPadding: statusPadding,
                                  trailingInset: SectionSwitch.footprint)
                        .opacity(showsStatus ? 1 : 0)
                        .allowsHitTesting(false)
                }
            }

            if !isMinimal {
                Divider()

                StatusBarView(bridge: environment.editor, background: statusBackground,
                              height: statusHeight, horizontalPadding: statusPadding,
                                  trailingInset: SectionSwitch.footprint)
            }
        }
    }

    private func refocusEditor() {
        DispatchQueue.main.async { environment.editor.focus() }
    }
}
