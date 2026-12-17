import SwiftUI

/// Custom, slim tab bar living in the (transparent) title bar.
struct TabBarView: View {
    let store: TabStore
    let onSelect: (UUID) -> Void
    let onClose: (ScratchTab) -> Void
    let onNewTab: () -> Void
    let onShowHistory: () -> Void
    let section: AppSection
    let onAddFiles: () -> Void
    /// iCloud sync (`nil` without iCloud): the sync button.
    let sync: TabSync?
    let isPinned: Bool
    let onTogglePin: () -> Void
    /// Minimal look: the buttons only show while the mouse is over the bar (the pin also while it is on).
    var showsButtonsOnHover = false

    @State private var isHovering = false

    /// Space for the traffic light buttons.
    private let leadingInset: CGFloat = 84
    private let spacing: CGFloat = 6
    private let maxTabWidth: CGFloat = 180
    /// Below this width tabs stop shrinking and the strip scrolls horizontally instead.
    private let minTabWidth: CGFloat = 96
    /// Free area right of the tabs (window drag, drop target for "move to end").
    private let minDragAreaWidth: CGFloat = 16

    @State private var stripWidth: CGFloat = 0

    var body: some View {
        HStack(spacing: spacing) {
            Color.clear
                .frame(width: leadingInset)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())

            if section == .notes {
                tabStrip
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(WindowDragGesture())
            }

            Group {
                if let sync {
                    SyncBarButton(sync: sync)
                }
                if section == .notes {
                    BarButton(systemImage: "plus", help: String(localized: "New Tab (⌘T)"), action: onNewTab)
                    BarButton(systemImage: "clock", help: String(localized: "History (⌘Y)"), action: onShowHistory)
                } else {
                    BarButton(systemImage: "plus", help: String(localized: "Add Files… (⌘O)"), action: onAddFiles)
                }
            }
            .opacity(buttonsVisible ? 1 : 0)
            BarButton(
                systemImage: isPinned ? "pin.fill" : "pin",
                help: String(localized: "Keep on Top (⌘⇧P)"),
                isActive: isPinned,
                action: onTogglePin
            )
            .opacity(buttonsVisible || isPinned ? 1 : 0)
            .padding(.trailing, 12)
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovering = hovering }
        }
    }

    private var buttonsVisible: Bool { !showsButtonsOnHover || isHovering }

    /// Tabs share the available width equally (up to `maxTabWidth`); if they would get narrower
    /// than `minTabWidth`, the strip scrolls so it never overlaps the traffic lights or the buttons.
    private var tabStrip: some View {
        let tabs = store.openTabs
        let tabWidth = Self.tabWidth(
            available: stripWidth - minDragAreaWidth,
            count: tabs.count,
            spacing: spacing,
            range: minTabWidth...maxTabWidth
        )

        return ScrollViewReader { proxy in
            // Read here, not outside: this closure is evaluated on its own.
            let _ = store.remoteRevision // titles of tabs changed via iCloud
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: spacing) {
                    // Titles are part of the data: ForEach doesn't redraw a row whose tab object
                    // stayed the same, even if its text changed via iCloud.
                    ForEach(tabs.map(TitledTab.init)) { row in
                        let tab = row.tab
                        TabItemView(
                            title: row.title,
                            isSelected: tab.id == store.selectedTab?.id,
                            width: tabWidth,
                            onSelect: { onSelect(tab.id) },
                            onClose: { onClose(tab) }
                        )
                        .id(tab.id)
                        .draggable(tab.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let first = items.first, let id = UUID(uuidString: first) else { return false }
                            store.moveTab(id, onto: tab.id)
                            return true
                        }
                    }

                    // Empty area: drags the window, accepts drops to move a tab to the end.
                    Color.clear
                        .frame(minWidth: minDragAreaWidth, maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(WindowDragGesture())
                        .dropDestination(for: String.self) { items, _ in
                            guard let first = items.first, let id = UUID(uuidString: first) else { return false }
                            store.moveTab(id, to: store.openTabs.count)
                            return true
                        }
                }
                .frame(minWidth: stripWidth, maxHeight: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
            .onChange(of: store.selectedTab?.id) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
    }

    static func tabWidth(available: CGFloat, count: Int, spacing: CGFloat, range: ClosedRange<CGFloat>) -> CGFloat {
        guard count > 0, available > 0 else { return range.upperBound }
        let share = (available - CGFloat(count) * spacing) / CGFloat(count)
        return min(max(share.rounded(.down), range.lowerBound), range.upperBound)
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

private struct TabItemView: View {
    let title: String
    let isSelected: Bool
    let width: CGFloat
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(isHovering || isSelected ? 1 : 0)
            .help(String(localized: "Close Tab (⌘W)"))
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(width: width, height: 28)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(isSelected ? 0.09 : (isHovering ? 0.045 : 0)))
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .help(title)
        .contextMenu {
            Button("Close Tab", action: onClose)
        }
    }
}

/// Saves, sends and fetches right away (⌘R); the arrows turn while it does.
private struct SyncBarButton: View {
    let sync: TabSync

    @State private var isHovering = false

    var body: some View {
        Button { sync.syncNow() } label: {
            Image(systemName: "arrow.trianglehead.2.clockwise")
                .font(.system(size: 13, weight: .regular))
                .symbolEffect(.rotate, options: .repeat(.continuous), isActive: sync.isSyncingNow)
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isHovering ? .primary : .secondary)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.06 : 0))
        )
        .onHover { isHovering = $0 }
        .help(String(localized: "Sync Now (⌘R)"))
        .accessibilityLabel(String(localized: "Sync Now"))
    }
}

private struct BarButton: View {
    let systemImage: String
    let help: String
    var isActive = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .regular))
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(isHovering ? .primary : .secondary))
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.06 : 0))
        )
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
