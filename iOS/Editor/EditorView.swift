import Observation
import SwiftUI
import UIKit

/// Bridges the UIKit editor to SwiftUI (status bar, copy messages, keyboard commands).
@MainActor
@Observable
final class EditorBridge: EditorStatusSource {
    @ObservationIgnored weak var coordinator: EditorCoordinator?

    /// Cursor position and counts for the status bar.
    var status = EditorStatus()
    /// Last copy, for the short confirmation at the bottom.
    var lastCopy: CopyMessage?

    struct CopyMessage: Equatable, Identifiable {
        let id = UUID()
        let result: EditorCoordinator.CopyResult
    }

    func focus() { coordinator?.focus() }
    func copySelectedLines() { coordinator?.copySelectedLines() }
}

/// SwiftUI wrapper around the `UITextView` based editor.
struct EditorView: UIViewRepresentable {
    let tabID: UUID?
    let content: String
    let font: UIFont
    let trimsCopiedLines: Bool
    let theme: EditorTheme?
    let look: EditorLook
    let bridge: EditorBridge
    let onChange: (UUID, String) -> Void
    let onFontSizeChange: (Double) -> Void

    func makeCoordinator() -> EditorCoordinator {
        EditorCoordinator(font: font)
    }

    func makeUIView(context: Context) -> EditorTextView {
        connect(context.coordinator)
        return context.coordinator.textView
    }

    func updateUIView(_ uiView: EditorTextView, context: Context) {
        connect(context.coordinator)
    }

    private func connect(_ coordinator: EditorCoordinator) {
        coordinator.onChange = onChange
        coordinator.onFontSizeChange = onFontSizeChange
        coordinator.onStatusChange = { [bridge] status in
            DispatchQueue.main.async {
                if bridge.status != status { bridge.status = status }
            }
        }
        coordinator.onCopy = { [bridge] result in
            bridge.lastCopy = EditorBridge.CopyMessage(result: result)
        }
        bridge.coordinator = coordinator
        coordinator.trimsCopiedLines = trimsCopiedLines
        coordinator.apply(theme: theme)
        coordinator.apply(font: font)
        coordinator.apply(look: look)
        coordinator.show(tabID: tabID, content: content)
    }
}
