import KeyboardShortcuts
import SwiftUI

struct SettingsView: View {
    let environment: AppEnvironment

    /// `-LedgepadSettingsTab style` opens the Style tab first (for screenshots).
    @State private var tab = UserDefaults.standard.string(forKey: "LedgepadSettingsTab") ?? "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettingsView(environment: environment)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag("general")
            StyleSettingsView(settings: environment.settings)
                .tabItem { Label("Style", systemImage: "paintpalette") }
                .tag("style")
            DevicesSettingsView(devices: environment.devices)
                .tabItem { Label("Devices", systemImage: "laptopcomputer.and.iphone") }
                .tag("devices")
        }
        .frame(width: 480)
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    let environment: AppEnvironment

    var body: some View {
        let loginItem = environment.loginItem
        let cloud = environment.cloudStatus
        let settings = environment.settings

        Form {
            Section {
                Toggle("Trim spaces at the start and end", isOn: Binding(
                    get: { settings.trimCopiedLines },
                    set: { settings.setTrimCopiedLines($0) }
                ))
            } header: {
                Text("Copying lines")
            } footer: {
                Text("Applies to the copy button, to ⌘C without a selection and to ⌘⇧C. The highlight shows exactly what gets copied.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Global shortcut") {
                    KeyboardShortcuts.Recorder(for: .toggleMainWindow)
                }
                Toggle("Launch at login", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.setEnabled($0) }
                ))
                if loginItem.requiresApproval {
                    HStack {
                        Text("Needs approval in System Settings › Login Items.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open…") { loginItem.openSystemSettings() }
                    }
                }
                if let error = loginItem.lastError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Toggle("Install updates automatically", isOn: Binding(
                    get: { environment.updates.automaticallyInstalls },
                    set: { environment.updates.setAutomaticallyInstalls($0) }
                ))
                LabeledContent("Version \(environment.updates.versionDescription)") {
                    Button("Check Now") { environment.updates.checkForUpdates() }
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Ledgepad checks for a new version once a day and installs it in the background while the window is closed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("iCloud") {
                    Label(cloud.localizedDescription, systemImage: cloud.symbolName)
                        .foregroundStyle(cloud.isSyncing ? .primary : .secondary)
                }
            } footer: {
                Text("Tab contents are end-to-end encrypted in your private iCloud database.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            loginItem.refresh()
            Task { await cloud.refresh() }
        }
    }
}

// MARK: - Devices

private struct DevicesSettingsView: View {
    let devices: DeviceRegistry?

    var body: some View {
        Form {
            if let devices {
                DeviceListSections(devices: devices)
            } else {
                Section {
                    Text("iCloud is not available, so Ledgepad keeps everything on this Mac.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Style

private struct StyleSettingsView: View {
    let settings: AppSettings

    var body: some View {
        let theme = settings.resolvedTheme
        let colors = EditorColors(theme: theme)

        Form {
            Section {
                Picker("Look", selection: Binding(
                    get: { settings.look },
                    set: { settings.setLook($0) }
                )) {
                    Text("Minimal").tag(EditorLook.minimal)
                    Text("Editor").tag(EditorLook.editor)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(settings.look == .minimal
                     ? "No line numbers: point at the left margin to copy a line. The status bar shows at the bottom edge, the buttons when you point at the tab bar."
                     : "Line numbers, status bar with line and column, buttons always visible.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                SkinPicker(settings: settings)
                .padding(.vertical, 4)
            } header: {
                Text("Skin")
            } footer: {
                Text("“System” follows the light or dark mode of macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(EditorTheme.ColorRole.allCases, id: \.self) { role in
                    ColorPicker(role.title, selection: settings.colorBinding(for: role), supportsOpacity: false)
                }
            } header: {
                Text("Colors")
            } footer: {
                Text("Changing a color saves it as your own skin. The other skins stay as they are.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Font", selection: Binding(
                    get: { settings.fontFamily },
                    set: { settings.setFontFamily($0) }
                )) {
                    Text("System (SF Pro)").tag(AppSettings.proportionalFontFamily)
                    Text(verbatim: "New York").tag(AppSettings.serifFontFamily)
                    Divider()
                    Text("System (SF Mono)").tag(AppSettings.systemFontFamily)
                    ForEach(fontFamilies(including: settings.fontFamily), id: \.self) { family in
                        Text(family).tag(family)
                    }
                }
                Stepper(value: Binding(
                    get: { settings.fontSize },
                    set: { settings.setFontSize($0) }
                ), in: FontSizeSteps.range, step: 1) {
                    LabeledContent("Font size") {
                        Text("\(Int(settings.fontSize)) pt")
                            .monospacedDigit()
                    }
                }
                Text(verbatim: "The quick brown fox – 0123456789 {}[]")
                    .font(Font(settings.editorFont))
                    .lineLimit(1)
                    .foregroundStyle(Color(nsColor: colors.text))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: colors.background), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            } header: {
                Text("Font")
            } footer: {
                Text("In the editor, ⌘+ and ⌘− change the size and ⌘0 resets it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Monospaced families, plus the stored one if it is not installed anymore (so the picker shows it).
    private func fontFamilies(including current: String) -> [String] {
        let families = AppSettings.monospacedFontFamilies
        let special = [AppSettings.systemFontFamily, AppSettings.proportionalFontFamily, AppSettings.serifFontFamily]
        if special.contains(current) || families.contains(current) { return families }
        return [current] + families
    }
}
