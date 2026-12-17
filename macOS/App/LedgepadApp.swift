import AppKit
import SwiftUI

@main
struct LedgepadApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The main window is an AppKit-managed NSWindow (see MainWindowController),
        // so it can be toggled instantly by the hotkey and the status item.
        Settings {
            SettingsView(environment: appDelegate.environment)
        }
        .commands {
            LedgepadCommands(windowController: appDelegate.windowController, updates: appDelegate.environment.updates, sync: appDelegate.environment.sync)
        }
    }
}

struct LedgepadCommands: Commands {
    let windowController: MainWindowController
    let updates: UpdateController
    let sync: TabSync?

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { updates.checkForUpdates() }
        }

        CommandGroup(replacing: .newItem) {
            Button("New Tab") { windowController.newTab() }
                .keyboardShortcut("t", modifiers: .command)
            Button("Reopen Closed Tab") { windowController.reopenClosedTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Divider()
            Button("Add Files…") { windowController.addFiles() }
                .keyboardShortcut("o", modifiers: .command)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Line") { windowController.copyCurrentLine() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Move Item Here") { windowController.moveFilesFromClipboard() }
                .keyboardShortcut("v", modifiers: [.command, .option])
        }

        CommandGroup(replacing: .textEditing) {
            Menu("Find") {
                Button("Find…") { windowController.find(.showFindInterface) }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Find Next") { windowController.find(.nextMatch) }
                    .keyboardShortcut("g", modifiers: .command)
                Button("Find Previous") { windowController.find(.previousMatch) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Use Selection for Find") { windowController.find(.setSearchString) }
                    .keyboardShortcut("e", modifiers: .command)
            }
        }

        // No help book and no sidebar in v1.
        CommandGroup(replacing: .help) {}
        CommandGroup(replacing: .sidebar) {}

        CommandGroup(before: .toolbar) {
            Button("Notes") { windowController.showSection(.notes) }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button("Files") { windowController.showSection(.files) }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Divider()
            Button("Sync Now") { sync?.syncNow() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(sync == nil)
            Divider()
            Button("Show History") { windowController.toggleHistory() }
                .keyboardShortcut("y", modifiers: .command)
            Divider()
            Button("Zoom In") { windowController.zoomIn() }
                .keyboardShortcut("+", modifiers: .command)
            Button("Zoom Out") { windowController.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
            Button("Actual Size") { windowController.resetZoom() }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            PinToggle(windowController: windowController)
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Divider()
        }

        CommandMenu("Tabs") {
            Button("Show Next Tab") { windowController.selectNextTab() }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Show Previous Tab") { windowController.selectPreviousTab() }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
            Divider()
            ForEach(1...9, id: \.self) { number in
                Button(number == 9 ? String(localized: "Go to Last Tab") : String(localized: "Go to Tab \(number)")) {
                    windowController.selectTab(number: number)
                }
                .keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: .command)
            }
        }
    }
}

/// "Keep on Top" with a checkmark that follows the pin button in the tab bar.
private struct PinToggle: View {
    let windowController: MainWindowController

    var body: some View {
        Toggle("Keep on Top", isOn: Binding(
            get: { windowController.isPinned },
            set: { _ in windowController.togglePinned() }
        ))
    }
}
