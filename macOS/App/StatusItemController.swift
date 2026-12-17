import AppKit

/// Menu bar icon. Left click toggles the window, right click (or ⌃-click) shows a small menu.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    struct Actions {
        var toggle: () -> Void
        var open: () -> Void
        var history: () -> Void
        var settings: () -> Void
        var checkForUpdates: () -> Void
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let actions: Actions

    init(actions: Actions) {
        self.actions = actions
        super.init()

        if let button = statusItem.button {
            button.image = MenuBarIcon.image()
            button.toolTip = "Ledgepad"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        menu.delegate = self
        menu.addItem(item(String(localized: "Open"), #selector(openClicked)))
        menu.addItem(item(String(localized: "History"), #selector(historyClicked)))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Settings…"), #selector(settingsClicked)))
        menu.addItem(item(String(localized: "Check for Updates…"), #selector(checkForUpdatesClicked)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: String(localized: "Quit Ledgepad"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if isRightClick {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
        } else {
            actions.toggle()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        // Detach again so the next left click reaches `statusItemClicked`.
        statusItem.menu = nil
    }

    @objc private func openClicked() { actions.open() }
    @objc private func historyClicked() { actions.history() }
    @objc private func settingsClicked() { actions.settings() }
    @objc private func checkForUpdatesClicked() { actions.checkForUpdates() }
}
