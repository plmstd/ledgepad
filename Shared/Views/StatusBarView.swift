import SwiftUI

/// Anything that publishes the editor status (the Mac and the iOS editor bridge).
@MainActor
protocol EditorStatusSource: AnyObject, Observable {
    var status: EditorStatus { get }
}

/// Slim bar below the editor: cursor position on the left, line / word / character counts on the right.
/// With a selection, the counts describe the selection. In narrow windows less important parts are
/// dropped (cursor position first, then lines and words) instead of being clipped.
struct StatusBarView<Source: EditorStatusSource>: View {
    let bridge: Source
    /// The skin's background, so the bar blends with the editor.
    let background: Color
    var fontSize: CGFloat = 11
    var height: CGFloat = 22
    var horizontalPadding: CGFloat = 10
    /// Extra room on the right for something floating over the bar (Mac: the Notes | Files switch).
    var trailingInset: CGFloat = 0

    var body: some View {
        let status = bridge.status

        ViewThatFits(in: .horizontal) {
            row(status, showsCursor: true, detail: .full)
            row(status, showsCursor: false, detail: .full)
            row(status, showsCursor: false, detail: .charactersOnly)
        }
        .font(.system(size: fontSize).monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, horizontalPadding)
        .padding(.trailing, trailingInset)
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(background)
    }

    private enum Detail { case full, charactersOnly }

    private func row(_ status: EditorStatus, showsCursor: Bool, detail: Detail) -> some View {
        HStack(spacing: 12) {
            if showsCursor {
                position(status)
            }
            Spacer(minLength: 8)
            if let selection = status.selection {
                Text("Selection:")
                    .foregroundStyle(.tertiary)
                counts(selection, detail: detail)
            } else {
                counts(status.document, detail: detail)
            }
        }
    }

    /// "Line 3, Column 7", or for a selection from its first to its last character:
    /// "Line 3, Column 5–12" (one line) / "Line 3, Column 5 – Line 6, Column 2" (several lines).
    private func position(_ status: EditorStatus) -> Text {
        let start = status.cursor
        guard let end = status.selectionEnd, end != start else {
            return Text("Line \(start.line), Column \(start.column)")
        }
        if end.line == start.line {
            return Text("Line \(start.line), Column \(start.column)–\(end.column)")
        }
        return Text("Line \(start.line), Column \(start.column) – Line \(end.line), Column \(end.column)")
    }

    @ViewBuilder
    private func counts(_ statistics: TextStatistics, detail: Detail) -> some View {
        if detail == .full {
            Text("\(statistics.lines) lines")
            Text("\(statistics.words) words")
        }
        Text("\(statistics.characters) characters")
    }
}
