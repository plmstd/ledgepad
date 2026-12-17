import SwiftUI

/// Notes | Files: two segments floating at the bottom right of the window, in Liquid Glass
/// (macOS 26 and later; a material before).
struct SectionSwitch: View {
    let section: AppSection
    let onSelect: (AppSection) -> Void

    /// Width including the padding around it, so the status bar can keep its text clear of it.
    static let footprint: CGFloat = 2 * SegmentButton.width + 2 + 2 * 4 + trailingPadding
    static let trailingPadding: CGFloat = 12
    static let bottomPadding: CGFloat = 10

    var body: some View {
        HStack(spacing: 2) {
            SegmentButton(systemImage: "text.alignleft", help: String(localized: "Notes (⌥⌘1)"), isSelected: section == .notes) {
                onSelect(.notes)
            }
            SegmentButton(systemImage: "photo.on.rectangle.angled", help: String(localized: "Files (⌥⌘2)"), isSelected: section == .files) {
                onSelect(.files)
            }
        }
        .padding(4)
        .glassCapsule()
        .padding(.trailing, Self.trailingPadding)
        .padding(.bottom, Self.bottomPadding)
    }
}

private struct SegmentButton: View {
    static let width: CGFloat = 40

    let systemImage: String
    let help: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                .frame(width: Self.width, height: 28)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // The text color (black, or white in dark skins) reads on the glass in both modes; blue didn't.
        .foregroundStyle(isSelected || isHovering ? .primary : .secondary)
        .background(Capsule().fill(Color.primary.opacity(isSelected ? 0.12 : (isHovering ? 0.05 : 0))))
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private extension View {
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
    }
}
