import SwiftUI

/// Scrollable row of tabs plus buttons for a new tab, syncing right away and the settings.
struct TabBarView: View {
    let store: TabStore
    /// `nil` without iCloud: then there is no sync button.
    let sync: TabSync?
    let onNewTab: () -> Void
    let onShowSettings: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ScrollViewReader { proxy in
                // Read here, not in `body`: this closure is evaluated on its own.
                let _ = store.remoteRevision // titles of tabs changed via iCloud
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        // Titles are part of the data: ForEach doesn't redraw a row whose tab object
                        // stayed the same, even if its text changed via iCloud.
                        ForEach(store.openTabs.map(TitledTab.init)) { row in
                            let tab = row.tab
                            TabChip(
                                title: row.title,
                                isSelected: tab.id == store.selectedTab?.id,
                                onSelect: { store.select(tab.id) },
                                onClose: { store.closeTab(tab) },
                                canMoveLeft: store.openTabs.first?.id != tab.id,
                                canMoveRight: store.openTabs.last?.id != tab.id,
                                onMove: { offset in
                                    guard let index = store.openTabs.firstIndex(where: { $0.id == tab.id }) else { return }
                                    store.moveTab(tab.id, to: index + offset)
                                }
                            )
                            .id(tab.id)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .onChange(of: store.selectedTab?.id) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
                }
            }

            BarButton(systemImage: "plus", label: "New Tab", action: onNewTab)
            if let sync {
                SyncButton(sync: sync)
            }
            BarButton(systemImage: "gearshape", label: "Settings", action: onShowSettings)
                .padding(.trailing, 4)
        }
        .frame(height: 48)
    }
}

/// A tab with its title as a value (see the `ForEach` above).
struct TitledTab: Identifiable, Equatable {
    let tab: ScratchTab
    let title: String
    init(_ tab: ScratchTab) { self.tab = tab; title = tab.displayTitle }
    var id: UUID { tab.id }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.tab.id == rhs.tab.id && lhs.title == rhs.title }
}

private struct TabChip: View {
    let title: String
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let canMoveLeft: Bool
    let canMoveRight: Bool
    let onMove: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .frame(maxWidth: 150, alignment: .leading)
            if isSelected {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Tab")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, isSelected ? 4 : 12)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(isSelected ? 0.09 : 0))
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("Close Tab", systemImage: "xmark", role: .destructive, action: onClose)
            if canMoveLeft {
                Button("Move Left", systemImage: "arrow.left") { onMove(-1) }
            }
            if canMoveRight {
                Button("Move Right", systemImage: "arrow.right") { onMove(1) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Saves, sends and fetches right away; the arrows turn while it does.
private struct SyncButton: View {
    let sync: TabSync

    var body: some View {
        Button { sync.syncNow() } label: {
            Image(systemName: "arrow.trianglehead.2.clockwise")
                .font(.system(size: 20))
                .symbolEffect(.rotate, options: .repeat(.continuous), isActive: sync.isSyncingNow)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Sync Now")
    }
}

private struct BarButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Big enough to hit easily: a 20 pt symbol in a 44 pt square (Apple's minimum tap size).
            Image(systemName: systemImage)
                .font(.system(size: 20))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(label)
    }
}
