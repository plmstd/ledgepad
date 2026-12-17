import SwiftUI

/// Closed tabs of the last 7 days. Click or Return restores; type to filter.
struct HistoryView: View {
    let store: TabStore
    let onRestore: (ScratchTab) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var entries: [ScratchTab] = []
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var searchFocused: Bool

    private var filtered: [ScratchTab] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter { $0.content.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search closed tabs", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($searchFocused)
                    .onSubmit(restoreHighlighted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Divider()

            if filtered.isEmpty {
                Group {
                    if query.isEmpty {
                        ContentUnavailableView(
                            "No Closed Tabs",
                            systemImage: "clock",
                            description: Text("Closed tabs are kept here for 7 days.")
                        )
                    } else {
                        ContentUnavailableView(
                            "No Results",
                            systemImage: "magnifyingglass",
                            description: Text("No closed tab contains this text.")
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(filtered.enumerated()), id: \.element.id) { index, tab in
                                HistoryRow(tab: tab, isHighlighted: index == highlighted)
                                    .id(tab.id)
                                    .onTapGesture { onRestore(tab) }
                                    .onHover { if $0 { highlighted = index } }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: highlighted) { _, newValue in
                        guard filtered.indices.contains(newValue) else { return }
                        proxy.scrollTo(filtered[newValue].id)
                    }
                }
            }

            Divider()

            HStack {
                Text("Closed tabs are deleted after 7 days.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 520, height: 440)
        .onAppear {
            entries = store.historyTabs()
            searchFocused = true
        }
        .onChange(of: query) { highlighted = 0 }
        .onKeyPress(.downArrow) {
            highlighted = min(highlighted + 1, max(filtered.count - 1, 0))
            return .handled
        }
        .onKeyPress(.upArrow) {
            highlighted = max(highlighted - 1, 0)
            return .handled
        }
    }

    private func restoreHighlighted() {
        guard filtered.indices.contains(highlighted) else { return }
        onRestore(filtered[highlighted])
    }
}

private struct HistoryRow: View {
    let tab: ScratchTab
    let isHighlighted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(tab.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 12)
                if let closedAt = tab.closedAt {
                    Text(closedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            let preview = TabTitle.preview(from: tab.content)
            if !preview.isEmpty {
                Text(preview)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHighlighted ? Color.accentColor.opacity(0.16) : .clear)
        )
        .contentShape(Rectangle())
    }
}
