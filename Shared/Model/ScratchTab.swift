import Foundation
import SwiftData

/// A single scratch tab. Stored locally; `TabSync` keeps it in sync with iCloud.
@Model
final class ScratchTab {
    var id: UUID = UUID()
    var content: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    /// Position in the tab bar (ascending). Kept while the tab is closed,
    /// so a restored tab returns to its old position.
    var sortIndex: Double = 0

    /// `nil` = open, a date = closed and listed in the history.
    var closedAt: Date?

    /// The tab as it is in iCloud, as far as this device knows (`cloud`).
    var cloudState: Data?

    init(
        id: UUID = UUID(),
        content: String = "",
        createdAt: Date = Date(),
        sortIndex: Double = 0,
        closedAt: Date? = nil
    ) {
        self.id = id
        self.content = content
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.sortIndex = sortIndex
        self.closedAt = closedAt
    }

    var isOpen: Bool { closedAt == nil }

    /// Empty or whitespace-only.
    var isBlank: Bool { TabTitle.isBlank(content) }

    /// Derived title (first non-empty line, shortened) or `nil` for an empty tab.
    var derivedTitle: String? { TabTitle.derive(from: content) }

    /// Title for display, falling back to "Untitled".
    var displayTitle: String { derivedTitle ?? String(localized: "Untitled") }

    /// The last version of this tab that this device got from iCloud or saved there, `nil` if it never
    /// was in iCloud. Its text is what changes from another device are merged against.
    var cloud: CloudTab? {
        get { cloudState.flatMap { try? JSONDecoder().decode(CloudTab.self, from: $0) } }
        set { cloudState = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
}

/// A tab as it is stored in iCloud (see `TabSync`).
struct CloudTab: Codable, Equatable {
    var content: String
    var createdAt: Date
    var sortIndex: Double
    var closedAt: Date?
    /// CloudKit's own fields of the record (its id and version tag), so the next save can say which
    /// version it builds on. Only `TabSync` reads them.
    var systemFields: Data?
}
