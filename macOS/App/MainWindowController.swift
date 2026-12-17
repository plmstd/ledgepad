import AppKit
import SwiftUI

/// Owns the single main window and the activation policy logic:
/// `.regular` (Dock icon + menu) while a window is visible, `.accessory` (menu bar only) otherwise.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private static let frameAutosaveName = "LedgepadMainWindow"
    /// Smallest content size at which tab bar, editor and status bar still lay out cleanly.
    static let minimumContentSize = NSSize(width: 400, height: 240)

    private let environment: AppEnvironment
    private var window: NSWindow?

    init(environment: AppEnvironment) {
        self.environment = environment
        super.init()
    }

    var isWindowVisible: Bool { window?.isVisible ?? false }

    /// Builds the window (hidden) up front so the first hotkey press is instant.
    func prepare() {
        _ = ensureWindow()
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }

        let window = LedgepadWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 460),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Ledgepad"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // An empty compact toolbar makes the title bar a little taller (more room for the tabs) and
        // keeps the traffic lights centered in it.
        window.toolbar = NSToolbar(identifier: "Main")
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.animationBehavior = .none // no slow open/close animation

        let hosting = NSHostingController(rootView: MainView(environment: environment))
        // Only the minimum size comes from SwiftUI (`.frame(minWidth:minHeight:)` in MainView);
        // the window size itself stays user-controlled.
        hosting.sizingOptions = [.minSize]
        window.contentViewController = hosting
        window.delegate = self

        window.setContentSize(NSSize(width: 680, height: 460))
        if !window.setFrameUsingName(Self.frameAutosaveName) {
            window.center()
        }
        enforceMinimumSize(window) // a saved frame may be smaller than the minimum
        window.setFrameAutosaveName(Self.frameAutosaveName)
        window.contentView?.layoutSubtreeIfNeeded()

        window.onEscape = { [weak self] in self?.handleEscape() }
        window.onZoomIn = { [weak self] in self?.environment.settings.zoomIn() }
        environment.editor.onEscape = { [weak self] in self?.handleEscape() }
        environment.settings.onPinnedChange = { [weak self] _ in self?.applyPinned() }
        environment.settings.onThemeChange = { [weak self] in self?.applyTheme() }

        self.window = window
        applyPinned()
        applyTheme()
        return window
    }

    private func enforceMinimumSize(_ window: NSWindow) {
        let content = window.contentRect(forFrameRect: window.frame)
        let minimum = Self.minimumContentSize
        guard content.width < minimum.width || content.height < minimum.height else { return }
        var frame = window.frame
        let size = window.frameRect(forContentRect: NSRect(
            origin: .zero,
            size: NSSize(width: max(content.width, minimum.width), height: max(content.height, minimum.height))
        )).size
        frame.origin.y -= size.height - frame.height // grow downwards, keep the top edge
        frame.size = size
        window.setFrame(frame, display: false)
    }

    // MARK: - Skin

    /// Dark skins make the whole window dark (tab bar, status bar, find bar, scroll bars);
    /// the background behind the tab bar matches the editor.
    private func applyTheme() {
        guard let window else { return }
        let colors = EditorColors(theme: environment.settings.resolvedTheme)
        window.appearance = colors.appearance
        window.backgroundColor = colors.background
    }

    // MARK: - Pinning

    /// Pinned: floats above other apps' windows and follows across Spaces.
    private func applyPinned() {
        guard let window else { return }
        if environment.settings.isPinned {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            window.level = .normal
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        }
    }

    func togglePinned() {
        environment.settings.togglePinned()
    }

    var isPinned: Bool { environment.settings.isPinned }

    // MARK: - Font size

    func zoomIn() { environment.settings.zoomIn() }
    func zoomOut() { environment.settings.zoomOut() }
    func resetZoom() { environment.settings.resetZoom() }

    // MARK: - Screen

    /// Moves the window to the screen the mouse pointer is on (keeping size and relative position).
    private func moveToActiveScreen(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        guard let target = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) else { return }
        let screens = NSScreen.screens
        let currentIndex = WindowPlacement.screenIndex(for: window.frame, in: screens.map(\.frame))
        if let currentIndex, screens[currentIndex] == target { return }
        let source = currentIndex.map { screens[$0].visibleFrame }
        let frame = WindowPlacement.frame(window.frame, from: source, to: target.visibleFrame)
        window.setFrame(frame, display: false)
    }

    // MARK: - Show / hide

    /// Hotkey & left click on the status item.
    func toggle() {
        if let window, window.isVisible, window.isKeyWindow, NSApp.isActive, !window.isMiniaturized {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let window = ensureWindow()
        environment.store.reload()
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        moveToActiveScreen(window)
        window.makeKeyAndOrderFront(nil)
        bringToFront(window)
        focusContent()
        DispatchQueue.main.async { [weak self] in self?.focusContent() }
    }

    /// The editor, or the files grid while Files is shown.
    private func focusContent() {
        if environment.ui.section == .notes {
            environment.editor.focus()
        } else {
            environment.ui.filesFocusRequest += 1
        }
    }

    /// `NSApp.activate()` only asks the active app to give way, and a click on the menu bar icon
    /// often doesn't count: the window then opened behind the app that was in front. So activate
    /// forcefully, and once more shortly after, when the switch to `.regular` has taken effect.
    private func bringToFront(_ window: NSWindow) {
        forceActivate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak window] in
            guard let self, let window, window.isVisible, !NSApp.isActive || !window.isKeyWindow else { return }
            self.forceActivate()
            window.makeKeyAndOrderFront(nil)
            self.focusContent()
        }
    }

    private func forceActivate() {
        NSApp.activate(ignoringOtherApps: true) // deprecated, but the cooperative activate() is what fails here
    }

    func hide() {
        environment.store.saveNow()
        window?.orderOut(nil)
        updateActivationPolicy()
        if !hasVisibleWindows {
            NSApp.hide(nil) // gives focus back to the previously active app
        }
    }

    var hasVisibleWindows: Bool {
        NSApp.windows.contains { window in
            window.isVisible && window.styleMask.contains(.titled) && window.sheetParent == nil && !(window is NSPanel)
        }
    }

    /// Dock icon + app menu only while a window is visible.
    func updateActivationPolicy() {
        let desired: NSApplication.ActivationPolicy = hasVisibleWindows ? .regular : .accessory
        if NSApp.activationPolicy() != desired {
            NSApp.setActivationPolicy(desired)
        }
    }

    /// Escape: closes the find bar if it is open, otherwise hides the window
    /// (back to the previous app – summon, paste/copy, Escape).
    private func handleEscape() {
        if environment.editor.dismissFindBar() { return }
        hide()
    }

    // MARK: - Tab commands

    /// Tab commands bring back the notes if Files is shown.
    private func focusEditorSoon() {
        environment.ui.section = .notes
        DispatchQueue.main.async { [environment] in environment.editor.focus() }
    }

    // MARK: - Files

    func showSection(_ section: AppSection) {
        if !isWindowVisible { show() }
        environment.ui.section = section
        focusContent()
    }

    /// ⌥⌘V: moves the files on the clipboard into Files.
    func moveFilesFromClipboard() {
        guard environment.ui.section == .files, isWindowVisible else { return NSSound.beep() }
        environment.fileImports.moveFromClipboard()
    }

    func addFiles() {
        showSection(.files)
        environment.ui.isChoosingFiles = true
    }

    func newTab() {
        if !isWindowVisible { show() }
        environment.store.newTab()
        focusEditorSoon()
    }

    func closeCurrentTab() {
        environment.store.closeSelectedTab()
        focusEditorSoon()
    }

    func reopenClosedTab() {
        if !isWindowVisible { show() }
        if environment.store.reopenLastClosedTab() == nil { NSSound.beep() }
        focusEditorSoon()
    }

    func selectTab(number: Int) {
        environment.store.selectTab(number: number)
        focusEditorSoon()
    }

    func selectNextTab() {
        environment.store.selectNextTab()
        focusEditorSoon()
    }

    func selectPreviousTab() {
        environment.store.selectPreviousTab()
        focusEditorSoon()
    }

    func toggleHistory() {
        if !isWindowVisible || !(window?.isKeyWindow ?? false) {
            show()
            environment.ui.isHistoryPresented = true
        } else {
            environment.ui.isHistoryPresented.toggle()
        }
    }

    func showHistory() {
        show()
        environment.ui.isHistoryPresented = true
    }

    func copyCurrentLine() {
        guard environment.ui.section == .notes else { return NSSound.beep() }
        environment.editor.copyCurrentLine()
    }

    func find(_ action: NSTextFinder.Action) {
        environment.ui.section = .notes
        environment.editor.performFindAction(action)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // ⌘W closes the current *tab*; the red close button hides the window. In Files, ⌘W hides it too.
        if environment.ui.section == .notes,
           let event = NSApp.currentEvent,
           event.type == .keyDown,
           event.charactersIgnoringModifiers?.lowercased() == "w",
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            closeCurrentTab()
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        environment.store.saveNow()
        environment.ui.isHistoryPresented = false
        DispatchQueue.main.async { [weak self] in self?.updateActivationPolicy() }
    }

    func windowDidResignKey(_ notification: Notification) {
        environment.store.saveNow()
    }

    /// Changes from other devices are fetched while the window can be seen (shown, not minimized, on this Space).
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        environment.sync?.setActive(window.occlusionState.contains(.visible))
    }

    /// Last line of defence: never let a resize go below the minimum content size.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let minimum = sender.frameRect(forContentRect: NSRect(origin: .zero, size: Self.minimumContentSize)).size
        return NSSize(width: max(frameSize.width, minimum.width), height: max(frameSize.height, minimum.height))
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        environment.editor.currentUndoManager
    }
}

/// Main window: routes Escape and ⌘= (zoom in on layouts without a ⌘+ key) to the controller.
final class LedgepadWindow: NSWindow {
    var onEscape: (() -> Void)?
    var onZoomIn: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "=" {
            onZoomIn?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
