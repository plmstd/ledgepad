import AppKit
import KeyboardShortcuts

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let hasLaunchedBeforeKey = "HasLaunchedBefore"

    let environment: AppEnvironment
    let windowController: MainWindowController
    private var statusItemController: StatusItemController?
    private var purgeTimer: Timer?
    private var windowObservers: [NSObjectProtocol] = []

    override init() {
        environment = AppEnvironment()
        windowController = MainWindowController(environment: environment)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.setActivationPolicy(.accessory)

        statusItemController = StatusItemController(actions: .init(
            toggle: { [weak self] in self?.windowController.toggle() },
            open: { [weak self] in self?.windowController.show() },
            history: { [weak self] in self?.windowController.showHistory() },
            settings: { [weak self] in self?.openSettings() },
            checkForUpdates: { [weak self] in self?.environment.updates.checkForUpdates() }
        ))

        KeyboardShortcuts.onKeyDown(for: .toggleMainWindow) { [weak self] in
            self?.windowController.toggle()
        }

        // Keep the activation policy in sync with visible windows (main window, Settings).
        let center = NotificationCenter.default
        windowObservers = [NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.windowController.updateActivationPolicy() }
            }
        }

        environment.loginItem.registerOnFirstLaunchIfNeeded()

        // Updates install on their own once no window is open (the app relaunches into the menu bar).
        environment.updates.isIdle = { [weak self] in !(self?.windowController.hasVisibleWindows ?? false) }
        environment.updates.start()

        // 7-day cleanup on launch and hourly afterwards.
        environment.store.purgeExpiredTabs()
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.environment.store.purgeExpiredTabs() }
        }
        timer.tolerance = 5 * 60
        RunLoop.main.add(timer, forMode: .common)
        purgeTimer = timer

        Task { await environment.cloudStatus.refresh() }

        #if DEBUG
        DemoContent.seedIfRequested(into: environment.store)
        DemoContent.seedFilesIfRequested(into: environment.files)
        // `-LedgepadShowFiles YES`: start in Files.
        if UserDefaults.standard.bool(forKey: "LedgepadShowFiles") { environment.ui.section = .files }
        DemoContent.simulateRemoteEditsIfRequested(store: environment.store)
        // `-LedgepadOpenSettings YES` opens Settings right after launch (for screenshots).
        if UserDefaults.standard.bool(forKey: "LedgepadOpenSettings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.openSettings() }
        }
        // `-LedgepadDebugSelection "location,length"` selects a range in the first tab (for screenshots).
        if let selection = UserDefaults.standard.string(forKey: "LedgepadDebugSelection") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.environment.editor.coordinator?.textView.setSelectedRange(NSRangeFromString(selection))
            }
        }
        #endif
        windowController.prepare()

        // A login launch (and every regular launch) stays in the menu bar.
        // Only the very first launch shows the window so the user finds the app.
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.hasLaunchedBeforeKey) {
            defaults.set(true, forKey: Self.hasLaunchedBeforeKey)
            windowController.show()
        }
        #if DEBUG
        // `-LedgepadShowWindow YES` shows the window right away (for screenshots).
        if defaults.bool(forKey: "LedgepadShowWindow") { windowController.show() }
        #endif
    }

    /// Opening the app again (Finder, Spotlight, Dock) shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowController.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        environment.store.saveNow()
    }

    func applicationWillResignActive(_ notification: Notification) {
        environment.store.saveNow()
    }

    /// Opens the SwiftUI `Settings` scene by triggering the standard "Settings…" menu item.
    func openSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
              let item = appMenu.items.first(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command }),
              let action = item.action
        else { return }
        NSApp.sendAction(action, to: item.target, from: item)
    }

}
