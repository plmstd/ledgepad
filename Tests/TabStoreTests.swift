import Foundation
import SwiftData
import Testing

/// Mutable clock for deterministic tests.
@MainActor
final class TestClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(by seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

@MainActor
@Suite("Tab store")
struct TabStoreTests {
    let container: ModelContainer
    let clock = TestClock()
    let store: TabStore

    init() {
        container = Persistence.makeInMemoryContainer()
        let clock = clock
        store = TabStore(context: container.mainContext, now: { clock.now })
    }

    private func allTabs() throws -> [ScratchTab] {
        try container.mainContext.fetch(FetchDescriptor<ScratchTab>())
    }

    @discardableResult
    private func makeTab(_ content: String) -> ScratchTab {
        clock.advance(by: 1)
        let tab = store.newTab()
        store.updateContent(of: tab.id, to: content)
        return tab
    }

    // MARK: - At least one tab

    @Test func startsWithOneEmptyTab() throws {
        #expect(store.openTabs.count == 1)
        #expect(store.selectedTab?.isBlank == true)
    }

    @Test func closingTheLastTabCreatesANewEmptyTab() throws {
        let only = try #require(store.openTabs.first)
        store.updateContent(of: only.id, to: "secret")
        store.closeTab(only)

        #expect(store.openTabs.count == 1)
        #expect(store.openTabs.first?.id != only.id)
        #expect(store.openTabs.first?.isBlank == true)
        #expect(store.selectedTabID == store.openTabs.first?.id)
    }

    @Test func reloadOnEmptyStoreCreatesTab() throws {
        // The container must outlive its context.
        let otherContainer = Persistence.makeInMemoryContainer()
        let other = TabStore(context: otherContainer.mainContext)
        #expect(other.openTabs.count == 1)
        #expect(try otherContainer.mainContext.fetch(FetchDescriptor<ScratchTab>()).count == 1)
    }

    // MARK: - Blank tabs

    @Test func blankTabsAreDeletedInsteadOfGoingToHistory() throws {
        let blank = makeTab("   \n ")
        store.closeTab(blank)

        #expect(store.historyTabs().isEmpty)
        #expect(try allTabs().contains { $0.id == blank.id } == false)
    }

    @Test func nonBlankTabsGoToHistory() throws {
        let tab = makeTab("hello")
        store.closeTab(tab)
        #expect(store.historyTabs().map(\.id) == [tab.id])
        #expect(tab.closedAt == clock.now)
    }

    // MARK: - Close & restore order (⌘⇧T)

    @Test func reopenRestoresMostRecentlyClosedFirst() throws {
        let a = makeTab("A")
        let b = makeTab("B")
        let c = makeTab("C")

        clock.advance(by: 10); store.closeTab(a)
        clock.advance(by: 10); store.closeTab(c)
        clock.advance(by: 10); store.closeTab(b)

        #expect(store.reopenLastClosedTab()?.id == b.id)
        #expect(store.reopenLastClosedTab()?.id == c.id)
        #expect(store.reopenLastClosedTab()?.id == a.id)
        #expect(store.reopenLastClosedTab() == nil)
    }

    @Test func restoredTabReturnsToItsOldPosition() throws {
        let first = try #require(store.openTabs.first)
        store.updateContent(of: first.id, to: "first")
        let middle = makeTab("middle")
        let last = makeTab("last")

        store.closeTab(middle)
        #expect(store.openTabs.map(\.id) == [first.id, last.id])

        store.reopenLastClosedTab()
        #expect(store.openTabs.map(\.id) == [first.id, middle.id, last.id])
        #expect(store.selectedTabID == middle.id)
    }

    @Test func restoringReplacesTheEmptyPlaceholderTab() throws {
        let only = try #require(store.openTabs.first)
        store.updateContent(of: only.id, to: "keep me")
        store.closeTab(only) // → automatic empty placeholder

        store.reopenLastClosedTab()
        #expect(store.openTabs.map(\.id) == [only.id])
    }

    @Test func closingSelectsRightNeighbour() throws {
        let first = try #require(store.openTabs.first)
        store.updateContent(of: first.id, to: "1")
        let second = makeTab("2")
        let third = makeTab("3")

        store.select(second.id)
        store.closeSelectedTab()
        #expect(store.selectedTabID == third.id)

        store.closeSelectedTab()
        #expect(store.selectedTabID == first.id)
    }

    // MARK: - 7-day cleanup

    @Test func purgeDeletesTabsClosedMoreThanSevenDaysAgo() throws {
        let old = makeTab("old")
        let recent = makeTab("recent")

        store.closeTab(old)
        clock.advance(by: 3 * 24 * 3600)
        store.closeTab(recent)
        clock.advance(by: 4 * 24 * 3600 + 60) // old: 7 days + 1 min, recent: 4 days

        #expect(store.purgeExpiredTabs() == 1)
        let ids = try allTabs().map(\.id)
        #expect(!ids.contains(old.id))
        #expect(ids.contains(recent.id))
        #expect(store.historyTabs().map(\.id) == [recent.id])
    }

    @Test func historyHidesExpiredTabsEvenBeforePurge() throws {
        let tab = makeTab("x")
        store.closeTab(tab)
        clock.advance(by: TabStore.historyRetention + 1)
        #expect(store.historyTabs().isEmpty)
        #expect(store.reopenLastClosedTab() == nil)
    }

    @Test func purgeKeepsOpenTabs() throws {
        let tab = makeTab("open")
        clock.advance(by: 30 * 24 * 3600)
        #expect(store.purgeExpiredTabs() == 0)
        #expect(store.openTabs.contains { $0.id == tab.id })
    }

    // MARK: - Navigation & ordering

    @Test func tabNumberShortcuts() throws {
        let first = try #require(store.openTabs.first)
        store.updateContent(of: first.id, to: "1")
        let second = makeTab("2")
        let third = makeTab("3")

        store.selectTab(number: 1)
        #expect(store.selectedTabID == first.id)
        store.selectTab(number: 2)
        #expect(store.selectedTabID == second.id)
        store.selectTab(number: 9) // last tab
        #expect(store.selectedTabID == third.id)
        store.selectNextTab() // wraps around
        #expect(store.selectedTabID == first.id)
        store.selectPreviousTab()
        #expect(store.selectedTabID == third.id)
    }

    @Test func moveTabReordersAndPersistsOrder() throws {
        let first = try #require(store.openTabs.first)
        store.updateContent(of: first.id, to: "1")
        let second = makeTab("2")
        let third = makeTab("3")

        store.moveTab(third.id, to: 0)
        #expect(store.openTabs.map(\.id) == [third.id, first.id, second.id])

        store.reload()
        #expect(store.openTabs.map(\.id) == [third.id, first.id, second.id])
    }

    @Test func contentChangesAreSaved() throws {
        let tab = try #require(store.openTabs.first)
        store.updateContent(of: tab.id, to: "draft")
        store.saveNow()
        #expect(container.mainContext.hasChanges == false)
        #expect(tab.content == "draft")
    }

    @Test func savesWhileTypingWithoutPause() async throws {
        store.saveDelay = .milliseconds(200)
        store.maxSaveDelay = .milliseconds(300)
        let tab = makeTab("")
        store.saveNow()
        let id = tab.id
        for i in 1...8 { // keeps typing every 80 ms, never pausing for 200 ms
            store.updateContent(of: id, to: String(repeating: "x", count: i))
            try await Task.sleep(for: .milliseconds(80))
        }
        let check = ModelContext(container)
        let saved = try #require(try check.fetch(FetchDescriptor<ScratchTab>(predicate: #Predicate { $0.id == id })).first)
        #expect(!saved.content.isEmpty)
    }

    // MARK: - iCloud

    /// The tab's current state went to iCloud.
    private func sync(_ tab: ScratchTab) {
        store.saveNow()
        store.cloudSaved(tab.id, as: store.cloudValues(of: tab.id)!)
    }

    /// The tab as another device saved it to iCloud, with `content`.
    private func remote(_ tab: ScratchTab, _ content: String, closed: Date? = nil) -> CloudTab {
        var values = tab.cloud ?? store.cloudValues(of: tab.id)!
        values.content = content
        values.closedAt = closed
        return values
    }

    @Test func newAndChangedTabsAreUnsynced() {
        let tab = makeTab("hello")
        store.saveNow()
        #expect(store.unsyncedTabIDs().contains(tab.id))
        sync(tab)
        #expect(!store.unsyncedTabIDs().contains(tab.id))
        store.updateContent(of: tab.id, to: "hello!")
        #expect(store.unsyncedTabIDs().contains(tab.id))
    }

    @Test func savesAreReportedWithDeletedTabs() {
        var reports: [[UUID]] = []
        store.onSave = { reports.append($0) }
        let tab = makeTab("")
        store.saveNow()
        store.closeTab(tab) // blank: deleted
        #expect(reports.count == 2)
        #expect(reports.last == [tab.id])
    }

    @Test func changeFromAnotherDeviceIsShown() {
        let tab = makeTab("hello")
        sync(tab)
        let revision = store.remoteRevision
        store.cloudChanged(tab.id, to: remote(tab, "hello from the iPhone"))
        #expect(tab.content == "hello from the iPhone")
        #expect(store.remoteRevision == revision + 1)
        #expect(!store.unsyncedTabIDs().contains(tab.id)) // nothing to send back
    }

    @Test func changeFromAnotherDeviceIsMergedWithEditsHere() {
        let tab = makeTab("first\nsecond")
        sync(tab)
        store.updateContent(of: tab.id, to: "first!\nsecond")
        store.cloudChanged(tab.id, to: remote(tab, "first\nsecond?"))
        #expect(tab.content == "first!\nsecond?")
        #expect(store.unsyncedTabIDs().contains(tab.id)) // the merged text goes to iCloud
    }

    @Test func lineDeletedOnAnotherDeviceDoesNotComeBack() {
        let tab = makeTab("buy milk\ncall mom\n")
        sync(tab)
        store.updateContent(of: tab.id, to: "buy milk\ncall mom\nwalk\n")
        store.cloudChanged(tab.id, to: remote(tab, "call mom\n"))
        #expect(tab.content == "call mom\nwalk\n")
    }

    @Test func sameLineChangedOnBothDevicesKeepsBoth() {
        let tab = makeTab("milk")
        sync(tab)
        store.updateContent(of: tab.id, to: "milk 2l")
        store.cloudChanged(tab.id, to: remote(tab, "oat milk"))
        #expect(tab.content == "milk 2l\noat milk")
    }

    @Test func tabNeverSyncedKeepsTheLinesOfBoth() {
        let tab = makeTab("a\nb")
        store.saveNow()
        let other = CloudTab(content: "a\nb\nc", createdAt: tab.createdAt, sortIndex: tab.sortIndex, closedAt: nil)
        store.cloudChanged(tab.id, to: other)
        #expect(tab.content == "a\nb\nc")
        #expect(!store.unsyncedTabIDs().contains(tab.id))
    }

    @Test func tabFromAnotherDeviceAppears() {
        let id = UUID()
        store.cloudChanged(id, to: CloudTab(content: "from the iPhone", createdAt: clock.now, sortIndex: 99, closedAt: nil))
        #expect(store.openTabs.last?.id == id)
        #expect(store.openTabs.last?.content == "from the iPhone")
        #expect(!store.unsyncedTabIDs().contains(id))
    }

    @Test func tabClosedOnAnotherDeviceCloses() {
        let tab = makeTab("notes")
        makeTab("other")
        sync(tab)
        store.cloudChanged(tab.id, to: remote(tab, "notes", closed: clock.now))
        #expect(!store.openTabs.contains { $0.id == tab.id })
        #expect(store.historyTabs().contains { $0.id == tab.id })
    }

    @Test func positionChangedHereStaysWhenTheTextChangesElsewhere() {
        let first = makeTab("first")
        let second = makeTab("second")
        sync(first)
        sync(second)
        store.moveTab(second.id, to: 0)
        let moved = second.sortIndex
        store.cloudChanged(second.id, to: remote(second, "second, edited on the iPhone"))
        #expect(second.sortIndex == moved)
        #expect(second.content == "second, edited on the iPhone")
        #expect(store.openTabs.first?.id == second.id)
    }

    @Test func tabDeletedOnAnotherDeviceIsDeleted() throws {
        let tab = makeTab("notes")
        makeTab("other")
        sync(tab)
        store.cloudDeleted(tab.id)
        #expect(!(try allTabs()).contains { $0.id == tab.id })
    }

    @Test func tabDeletedOnAnotherDeviceIsKeptIfEditedHere() throws {
        let tab = makeTab("notes")
        sync(tab)
        store.updateContent(of: tab.id, to: "notes, still typing")
        store.cloudDeleted(tab.id)
        #expect((try allTabs()).contains { $0.id == tab.id })
        #expect(store.unsyncedTabIDs().contains(tab.id))
    }

    @Test func forgettingTheCloudStateSendsEverythingAgain() {
        let tab = makeTab("notes")
        sync(tab)
        store.forgetCloudState()
        #expect(store.unsyncedTabIDs().contains(tab.id))
    }
}
