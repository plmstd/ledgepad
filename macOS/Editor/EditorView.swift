import AppKit
import Observation
import SwiftUI

/// Bridges the AppKit editor to SwiftUI and to the menu commands.
@MainActor
@Observable
final class EditorBridge: EditorStatusSource {
    @ObservationIgnored weak var coordinator: EditorCoordinator?
    /// Escape in the editor or the window (set by the window controller).
    @ObservationIgnored var onEscape: (() -> Void)?

    /// Cursor position and counts for the status bar.
    var status = EditorStatus()

    var currentUndoManager: UndoManager? { coordinator?.currentUndoManager }
    func focus() { coordinator?.focus() }
    func copyCurrentLine() { coordinator?.copyCurrentLine() }
    func performFindAction(_ action: NSTextFinder.Action) { coordinator?.performFindAction(action) }
    /// Closes the find bar if it is open. Returns `false` if there was none.
    func dismissFindBar() -> Bool { coordinator?.dismissFindBar() ?? false }
}

/// SwiftUI wrapper around the `NSTextView` based editor.
struct EditorView: NSViewRepresentable {
    let tabID: UUID?
    let content: String
    let font: NSFont
    let trimsCopiedLines: Bool
    let theme: EditorTheme?
    let look: EditorLook
    let bridge: EditorBridge
    /// `false` while Files is shown: hidden, so neither its text cursor nor its pointer shows through.
    var isVisible = true
    let onChange: (UUID, String) -> Void

    func makeCoordinator() -> EditorCoordinator {
        EditorCoordinator(font: font)
    }

    func makeNSView(context: Context) -> NSScrollView {
        connect(context.coordinator)
        return context.coordinator.scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        connect(context.coordinator)
        if nsView.isHidden == isVisible {
            nsView.isHidden = !isVisible
            if !isVisible, let window = nsView.window, let responder = window.firstResponder as? NSView,
               responder.isDescendant(of: nsView) {
                window.makeFirstResponder(nil)
            }
        }
    }

    private func connect(_ coordinator: EditorCoordinator) {
        coordinator.onChange = onChange
        coordinator.onStatusChange = { [bridge] status in
            // Deferred: the first update can happen while SwiftUI is updating this view.
            DispatchQueue.main.async {
                if bridge.status != status { bridge.status = status }
            }
        }
        coordinator.onEscape = { [bridge] in bridge.onEscape?() }
        bridge.coordinator = coordinator
        coordinator.apply(font: font)
        coordinator.trimsCopiedLines = trimsCopiedLines
        coordinator.apply(theme: theme)
        coordinator.apply(look: look)
        coordinator.show(tabID: tabID, content: content)
    }
}
