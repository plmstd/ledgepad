import SwiftUI

/// The history as a sheet of its own (⌘Y with a keyboard on iPad).
struct HistoryView: View {
    let store: TabStore
    let onRestore: (ScratchTab) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HistoryList(store: store, onRestore: onRestore)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// Closed tabs of the last 7 days. Tap restores; search filters by content. Also shown in Settings.
struct HistoryList: View {
    let store: TabStore
    let onRestore: (ScratchTab) -> Void

    @State private var entries: [ScratchTab] = []
    @State private var query = ""

    private var filtered: [ScratchTab] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter { $0.content.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        List(filtered) { tab in
            Button { onRestore(tab) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(tab.displayTitle)
                            .font(.headline)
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
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle()) // the whole row is tappable, not just the text
            }
            .buttonStyle(.plain)
        }
        .overlay {
            if filtered.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView(
                        "No Closed Tabs",
                        systemImage: "clock",
                        description: Text("Closed tabs are kept here for 7 days.")
                    )
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .searchable(text: $query, prompt: "Search closed tabs")
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { entries = store.historyTabs() }
    }
}
