import SwiftUI

struct SettingsView: View {
    let settings: AppSettings
    let cloud: CloudStatusMonitor
    let store: TabStore
    /// This device and the others (`nil` without iCloud).
    let devices: DeviceRegistry?
    /// A closed tab was tapped in the history.
    let onRestore: (ScratchTab) -> Void

    @Environment(\.dismiss) private var dismiss

    /// UITextView derives the selection color from the cursor color, so iOS offers no separate selection color.
    private let roles = EditorTheme.ColorRole.allCases.filter { $0 != .selection }

    var body: some View {
        let colors = EditorColors(theme: settings.resolvedTheme)

        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        HistoryList(store: store, onRestore: onRestore)
                    } label: {
                        Label("History", systemImage: "clock")
                    }
                } footer: {
                    Text("Closed tabs are kept here for 7 days.")
                }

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
                         ? "No line numbers: tap the left margin next to a line to copy it. The status bar shows while text is selected."
                         : "Line numbers and a status bar with line, column and counts.")
                }

                Section {
                    Toggle("Trim spaces at the start and end", isOn: Binding(
                        get: { settings.trimCopiedLines },
                        set: { settings.setTrimCopiedLines($0) }
                    ))
                } header: {
                    Text("Copying lines")
                } footer: {
                    Text(settings.look == .minimal
                         ? "Tap the left margin next to a line to copy it. Touch and hold there, then drag to copy several lines. With trimming, shared indentation is removed as well."
                         : "Tap a line number to copy the line. Touch and hold a line number, then drag to copy several lines. With trimming, shared indentation is removed as well.")
                }

                Section {
                    SkinPicker(settings: settings)
                        .padding(.vertical, 6)
                } header: {
                    Text("Skin")
                } footer: {
                    Text("“System” follows the light or dark mode of iOS.")
                }

                Section {
                    ForEach(roles, id: \.self) { role in
                        ColorPicker(role.title, selection: settings.colorBinding(for: role), supportsOpacity: false)
                    }
                } header: {
                    Text("Colors")
                } footer: {
                    Text("Changing a color saves it as your own skin. The other skins stay as they are.")
                }

                Section {
                    Picker("Font", selection: Binding(
                        get: { settings.fontFamily },
                        set: { settings.setFontFamily($0) }
                    )) {
                        Text("System (SF Pro)").tag(AppSettings.proportionalFontFamily)
                        Text(verbatim: "New York").tag(AppSettings.serifFontFamily)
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
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Color(colors.text))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(colors.background), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                } header: {
                    Text("Font")
                } footer: {
                    Text("Pinch in the editor to change the size.")
                }

                if let devices {
                    Section {
                        NavigationLink {
                            Form { DeviceListSections(devices: devices) }
                                .navigationTitle("Devices")
                        } label: {
                            LabeledContent {
                                Text("\(devices.devices.count)")
                            } label: {
                                Label("Devices", systemImage: "laptopcomputer.and.iphone")
                            }
                        }
                    } footer: {
                        Text(devices.hasOtherDevices
                             ? "Notes and files sync between your devices."
                             : "Only this device uses Ledgepad: files stay on it until you open Ledgepad on another device.")
                    }
                }

                Section {
                    HStack(spacing: 12) {
                        Text("iCloud")
                            .layoutPriority(1)
                        Spacer(minLength: 0)
                        Label(cloud.localizedDescription, systemImage: cloud.symbolName)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(cloud.isSyncing ? .primary : .secondary)
                    }
                } footer: {
                    Text("Tab contents are end-to-end encrypted in your private iCloud database.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await cloud.refresh() }
    }

    private func fontFamilies(including current: String) -> [String] {
        let families = AppSettings.monospacedFontFamilies
        let special = [AppSettings.systemFontFamily, AppSettings.proportionalFontFamily, AppSettings.serifFontFamily]
        if special.contains(current) || families.contains(current) { return families }
        return [current] + families
    }
}
