import Foundation
import Observation
import SwiftData
import os

/// Platform-independent tab management: open/close/restore, ordering, history,
/// autosave (debounced), the 7-day cleanup, and taking in changes from iCloud (see `TabSync`).
@MainActor
@Observable
final class TabStore {
    /// Closed tabs are kept for 7 days, then deleted for good (locally and in iCloud).
    static let historyRetention: TimeInterval = 7 * 24 * 60 * 60

    private(set) var openTabs: [ScratchTab] = []
    private(set) var selectedTabID: UUID?

    /// Goes up whenever iCloud changed the text of an open tab, so views that show tab contents
    /// update right away.
    private(set) var remoteRevision = 0

    @ObservationIgnored let context: ModelContext
    /// Saving waits for a short pause in typing, but never longer than `maxSaveDelay` after the
    /// first unsaved edit, so the other devices also see text while it is being typed.
    @ObservationIgnored var saveDelay: Duration = .milliseconds(400)
    @ObservationIgnored var maxSaveDelay: Duration = .milliseconds(1500)
    @ObservationIgnored private var firstUnsavedEdit: ContinuousClock.Instant?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "Ledgepad", category: "TabStore")

    /// Called after every save, with the tabs deleted in it (`TabSync` then sends what changed).
    @ObservationIgnored var onSave: ((_ deletedTabs: [UUID]) -> Void)?

    init(context: ModelContext, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.now = now
        context.autosaveEnabled = false
        reload()
    }

    // MARK: - Queries

    var selectedTab: ScratchTab? {
        openTabs.first { $0.id == selectedTabID } ?? openTabs.first
    }

    var selectedIndex: Int? {
        openTabs.firstIndex { $0.id == selectedTabID }
    }

    /// All closed tabs, most recently closed first.
    func closedTabs() -> [ScratchTab] {
        let descriptor = FetchDescriptor<ScratchTab>(predicate: #Predicate { $0.closedAt != nil })
        let tabs = (try? context.fetch(descriptor)) ?? []
        return tabs.sorted { ($0.closedAt ?? .distantPast) > ($1.closedAt ?? .distantPast) }
    }

    /// Closed tabs of the last 7 days, most recently closed first.
    func historyTabs() -> [ScratchTab] {
        let cutoff = now().addingTimeInterval(-Self.historyRetention)
        return closedTabs().filter { ($0.closedAt ?? .distantPast) >= cutoff }
    }

    // MARK: - Loading

    /// Re-reads the open tabs and guarantees at least one tab.
    func reload() {
        let descriptor = FetchDescriptor<ScratchTab>(predicate: #Predicate { $0.closedAt == nil })
        let fetched = ((try? context.fetch(descriptor)) ?? []).sorted(by: Self.isOrderedBefore)
        if fetched.map(\.id) != openTabs.map(\.id) {
            openTabs = fetched
        }
        if openTabs.isEmpty {
            newTab()
        } else if selectedTabID == nil || !openTabs.contains(where: { $0.id == selectedTabID }) {
            selectedTabID = openTabs.first?.id
        }
    }

    // MARK: - Tabs

    /// Opens a new tab at the end of the tab bar and selects it.
    @discardableResult
    func newTab(content: String = "") -> ScratchTab {
        let sortIndex = (openTabs.map(\.sortIndex).max()).map { $0 + 1 } ?? 0
        let tab = ScratchTab(content: content, createdAt: now(), sortIndex: sortIndex)
        context.insert(tab)
        openTabs.append(tab)
        selectedTabID = tab.id
        saveNow()
        return tab
    }

    func select(_ id: UUID) {
        guard openTabs.contains(where: { $0.id == id }) else { return }
        selectedTabID = id
    }

    /// ⌘1…⌘9 (1-based). Like in browsers, ⌘9 always jumps to the last tab.
    func selectTab(number: Int) {
        guard !openTabs.isEmpty, number >= 1 else { return }
        let index = number >= 9 ? openTabs.count - 1 : number - 1
        guard openTabs.indices.contains(index) else { return }
        selectedTabID = openTabs[index].id
    }

    func selectNextTab() { cycleSelection(by: 1) }
    func selectPreviousTab() { cycleSelection(by: -1) }

    private func cycleSelection(by offset: Int) {
        guard !openTabs.isEmpty else { return }
        let current = selectedIndex ?? 0
        let next = (current + offset + openTabs.count) % openTabs.count
        selectedTabID = openTabs[next].id
    }

    func closeSelectedTab() {
        if let tab = selectedTab { closeTab(tab) }
    }

    /// Closes without confirmation. Blank tabs are deleted right away and never
    /// appear in the history. Closing the last tab opens a fresh, empty one.
    func closeTab(_ tab: ScratchTab) {
        guard let index = openTabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let wasSelected = tab.id == selectedTabID || selectedTabID == nil
        if tab.isBlank {
            context.delete(tab)
        } else {
            tab.closedAt = now()
        }
        openTabs.remove(at: index)

        if openTabs.isEmpty {
            newTab() // also saves
            return
        }
        if wasSelected {
            // Prefer the right neighbour, like browsers do.
            selectedTabID = openTabs[min(index, openTabs.count - 1)].id
        }
        saveNow()
    }

    /// ⌘⇧T: restores the most recently closed tab; repeated calls go further back.
    @discardableResult
    func reopenLastClosedTab() -> ScratchTab? {
        guard let tab = historyTabs().first else { return nil }
        restore(tab)
        return tab
    }

    /// Restores a closed tab at its old position (its `sortIndex` was kept) and selects it.
    func restore(_ tab: ScratchTab) {
        guard tab.closedAt != nil else {
            select(tab.id)
            return
        }
        // An automatically created, still empty placeholder tab is replaced by the restored one.
        if openTabs.count == 1, let placeholder = openTabs.first, placeholder.isBlank {
            context.delete(placeholder)
            openTabs.removeAll()
        }
        tab.closedAt = nil
        openTabs.append(tab)
        openTabs.sort(by: Self.isOrderedBefore)
        selectedTabID = tab.id
        saveNow()
    }

    /// Moves a tab to `destination` (index in the resulting tab order).
    func moveTab(_ id: UUID, to destination: Int) {
        guard let from = openTabs.firstIndex(where: { $0.id == id }) else { return }
        var tabs = openTabs
        let tab = tabs.remove(at: from)
        let target = max(0, min(destination, tabs.count))
        tabs.insert(tab, at: target)

        let previous = target > 0 ? tabs[target - 1].sortIndex : nil
        let next = target < tabs.count - 1 ? tabs[target + 1].sortIndex : nil
        switch (previous, next) {
        case let (p?, n?) where n - p > 1e-6:
            tab.sortIndex = (p + n) / 2
        case let (p?, nil):
            tab.sortIndex = p + 1
        case let (nil, n?):
            tab.sortIndex = n - 1
        case (nil, nil):
            tab.sortIndex = 0
        default:
            // No room between neighbours (ties / precision): renumber all open tabs.
            for (offset, item) in tabs.enumerated() { item.sortIndex = Double(offset) }
        }
        openTabs = tabs
        saveNow()
    }

    /// Drag & drop: drops tab `id` onto the tab `targetID`.
    func moveTab(_ id: UUID, onto targetID: UUID) {
        guard id != targetID, let target = openTabs.firstIndex(where: { $0.id == targetID }) else { return }
        moveTab(id, to: target)
    }

    // MARK: - Content & saving

    /// Called on every edit. Saving is debounced.
    func updateContent(of id: UUID, to text: String) {
        guard let tab = openTabs.first(where: { $0.id == id }), tab.content != text else { return }
        tab.content = text
        tab.updatedAt = now()
        scheduleSave()
    }

    func scheduleSave() {
        pendingSave?.cancel()
        let clock = ContinuousClock()
        let first = firstUnsavedEdit ?? clock.now
        firstUnsavedEdit = first
        let delay = max(.zero, min(saveDelay, maxSaveDelay - (clock.now - first)))
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Immediate save (window closed, app quits, structural changes).
    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        firstUnsavedEdit = nil
        guard context.hasChanges else { return }
        let deleted = context.deletedModelsArray.compactMap { ($0 as? ScratchTab)?.id }
        do {
            try context.save()
        } catch {
            logger.error("Saving failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        onSave?(deleted)
    }

    // MARK: - iCloud (see TabSync)

    /// Tabs (open or closed) whose state is not in iCloud yet.
    func unsyncedTabIDs() -> [UUID] {
        let tabs = (try? context.fetch(FetchDescriptor<ScratchTab>())) ?? []
        return tabs.filter(Self.differsFromCloud).map(\.id)
    }

    /// What to save to iCloud for a tab: its current state, with the version of the record it builds on.
    func cloudValues(of id: UUID) -> CloudTab? {
        guard let tab = tab(withID: id) else { return nil }
        return CloudTab(content: tab.content, createdAt: tab.createdAt, sortIndex: tab.sortIndex,
                        closedAt: tab.closedAt, systemFields: tab.cloud?.systemFields)
    }

    /// A save went through: iCloud now has `saved`.
    func cloudSaved(_ id: UUID, as saved: CloudTab) {
        guard let tab = tab(withID: id) else { return }
        tab.cloud = saved
        saveNow()
    }

    /// iCloud has another version of a tab: saved by another device, fetched or sent back because a
    /// save from here was refused. What was changed here since the last version this device saw is kept:
    /// both are merged (see `TextMerge`), and the result is saved to iCloud again if it differs.
    func cloudChanged(_ id: UUID, to remote: CloudTab) {
        guard let tab = tab(withID: id) else {
            let tab = ScratchTab(id: id, content: remote.content, createdAt: remote.createdAt,
                                 sortIndex: remote.sortIndex, closedAt: remote.closedAt)
            tab.cloud = remote
            context.insert(tab)
            saveNow()
            if tab.isOpen { reload() }
            return
        }
        let wasOpen = tab.isOpen
        let content: String
        if let base = tab.cloud {
            content = TextMerge.merge(base: base.content, local: tab.content, remote: remote.content)
            if tab.sortIndex == base.sortIndex { tab.sortIndex = remote.sortIndex }
            if Self.sameDate(tab.closedAt, base.closedAt) { tab.closedAt = remote.closedAt }
        } else {
            // Never synced before (both devices had it already when they started syncing this way).
            content = TextMerge.union(tab.content, remote.content)
            tab.sortIndex = remote.sortIndex
            tab.closedAt = remote.closedAt
        }
        tab.cloud = remote
        let textChanged = content != tab.content
        if textChanged {
            tab.content = content
            tab.updatedAt = now()
        }
        saveNow()
        reload() // the tab may have been closed, restored or moved
        if textChanged, wasOpen || tab.isOpen { remoteRevision += 1 }
    }

    /// The tab was deleted in iCloud (closed while blank, or older than 7 days in the history).
    /// Kept if it was changed here in the meantime: then it goes to iCloud again.
    func cloudDeleted(_ id: UUID) {
        guard let tab = tab(withID: id) else { return }
        if tab.cloud == nil || Self.differsFromCloud(tab) {
            tab.cloud = nil
        } else {
            context.delete(tab)
        }
        saveNow()
        reload()
    }

    /// Forgets what iCloud has, for one tab or all (other iCloud account, data in iCloud deleted):
    /// they are saved to iCloud again.
    func forgetCloudState(of id: UUID? = nil) {
        let tabs = id.map { [tab(withID: $0)].compactMap { $0 } } ?? ((try? context.fetch(FetchDescriptor<ScratchTab>())) ?? [])
        for tab in tabs { tab.cloud = nil }
        saveNow()
    }

    private func tab(withID id: UUID) -> ScratchTab? {
        if let tab = openTabs.first(where: { $0.id == id }) { return tab }
        return try? context.fetch(FetchDescriptor<ScratchTab>(predicate: #Predicate { $0.id == id })).first
    }

    static func differsFromCloud(_ tab: ScratchTab) -> Bool {
        guard let cloud = tab.cloud else { return true }
        return tab.content != cloud.content || tab.sortIndex != cloud.sortIndex || !sameDate(tab.closedAt, cloud.closedAt)
    }

    /// iCloud keeps dates to the millisecond.
    private static func sameDate(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): abs(a.timeIntervalSince(b)) < 0.01
        default: false
        }
    }

    // MARK: - Cleanup

    /// Permanently deletes tabs closed more than 7 days ago (also from iCloud).
    @discardableResult
    func purgeExpiredTabs() -> Int {
        let cutoff = now().addingTimeInterval(-Self.historyRetention)
        let expired = closedTabs().filter { ($0.closedAt ?? .distantFuture) < cutoff }
        guard !expired.isEmpty else { return 0 }
        expired.forEach(context.delete)
        saveNow()
        logger.info("Purged \(expired.count) expired tab(s)")
        return expired.count
    }

    // MARK: - Ordering

    static func isOrderedBefore(_ lhs: ScratchTab, _ rhs: ScratchTab) -> Bool {
        if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
        return lhs.createdAt < rhs.createdAt
    }
}
