import SwiftUI

extension Color {
    init(_ rgb: RGBColor) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

/// Grid of skin cards (System, presets, and "Custom" once the user changed a color).
struct SkinPicker: View {
    let settings: AppSettings
    var columns = 3

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 14) {
            ForEach(skins, id: \.id) { skin in
                SkinCard(name: skin.name, theme: skin.theme, isSelected: settings.themeID == skin.id) {
                    settings.selectTheme(skin.id)
                }
            }
        }
    }

    private struct Skin {
        let id: String
        let name: LocalizedStringKey
        let theme: EditorTheme?
    }

    private var skins: [Skin] {
        var list = [Skin(id: EditorTheme.systemID, name: "System", theme: nil)]
        list += EditorTheme.presets.map { Skin(id: $0.id, name: Self.name(of: $0.id), theme: $0) }
        if let custom = settings.customTheme {
            list.append(Skin(id: EditorTheme.customID, name: "Custom", theme: custom))
        }
        return list
    }

    private static func name(of id: String) -> LocalizedStringKey {
        switch id {
        case EditorTheme.light.id: "Light"
        case EditorTheme.paper.id: "Paper"
        case EditorTheme.dark.id: "Dark"
        case EditorTheme.slate.id: "Slate"
        case EditorTheme.midnight.id: "Midnight"
        default: LocalizedStringKey(id)
        }
    }
}

extension EditorTheme.ColorRole {
    var title: LocalizedStringKey {
        switch self {
        case .background: "Background"
        case .text: "Text"
        case .lineNumber: "Line numbers"
        case .selection: "Selection"
        case .cursor: "Cursor"
        }
    }
}

extension AppSettings {
    /// Binding for a color picker: shows the current skin's color, writing creates the "Custom" skin.
    func colorBinding(for role: EditorTheme.ColorRole) -> Binding<Color> {
        Binding(
            get: {
                let theme = self.resolvedTheme ?? EditorColors.systemSnapshot()
                return Color(theme[role])
            },
            set: { color in
                guard let rgb = PlatformColor(color).rgbColor(over: nil) else { return }
                self.setColor(rgb, for: role)
            }
        )
    }
}

/// A small editor mock-up in the skin's colors: line numbers, a few text lines, a selection and the cursor.
struct SkinCard: View {
    let name: LocalizedStringKey
    /// `nil` = System skin (half light, half dark).
    let theme: EditorTheme?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.15),
                                          lineWidth: isSelected ? 2.5 : 1)
                    )
                Text(name)
                    .font(.callout)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var preview: some View {
        if let theme {
            Mock(theme: theme)
        } else {
            HStack(spacing: 0) {
                Mock(theme: .light)
                Mock(theme: .dark)
            }
        }
    }

    private struct Mock: View {
        let theme: EditorTheme

        var body: some View {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .trailing, spacing: 5) {
                    ForEach(0..<4, id: \.self) { _ in
                        Capsule().fill(Color(theme.lineNumber)).frame(width: 5, height: 3.5)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(Color(theme.text)).frame(width: 46, height: 3.5)
                    HStack(spacing: 4) {
                        Capsule().fill(Color(theme.text)).frame(width: 14, height: 3.5)
                        Capsule().fill(Color(theme.text)).frame(width: 20, height: 3.5)
                            .background(Color(theme.selection).padding(-2.5))
                    }
                    HStack(spacing: 1.5) {
                        Capsule().fill(Color(theme.text)).frame(width: 28, height: 3.5)
                        Rectangle().fill(Color(theme.cursor)).frame(width: 1.5, height: 8)
                    }
                    Capsule().fill(Color(theme.text)).frame(width: 36, height: 3.5)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .padding(.top, 10)
            // minWidth 0: on narrow screens the mock-up is cropped instead of widening the card.
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(theme.background))
        }
    }
}
