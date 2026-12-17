import SwiftUI

/// Settings › Devices (Mac: a tab, iPhone: a page): the name of this device and every device that
/// uses Ledgepad with this iCloud account.
struct DeviceListSections: View {
    let devices: DeviceRegistry

    @State private var name = ""
    @FocusState private var isEditingName: Bool

    var body: some View {
        Section {
            TextField(nameLabel, text: $name, prompt: Text(DeviceRegistry.current.name))
                .focused($isEditingName)
                .onSubmit { devices.rename(name) }
                .onChange(of: isEditingName) { _, editing in
                    if !editing { devices.rename(name) }
                }
        } header: {
            Text("Name")
        } footer: {
            footnote("Shown in the device list on your other devices.")
        }

        Section {
            ForEach(devices.devices) { device in
                let isThisDevice = device.id == devices.thisDevice.id
                #if os(iOS)
                DeviceRow(device: device, isThisDevice: isThisDevice)
                    .deleteDisabled(isThisDevice)
                #else
                DeviceRow(device: device, isThisDevice: isThisDevice,
                          remove: isThisDevice ? nil : { devices.remove(device.id) })
                #endif
            }
            #if os(iOS)
            .onDelete { offsets in
                for index in offsets { devices.remove(devices.devices[index].id) }
            }
            #endif
        } header: {
            Text("Devices")
        } footer: {
            footnote(devices.hasOtherDevices
                ? "Notes and files sync between these devices. A device not used for 30 days stops counting. Remove devices you no longer have; one still in use comes back the next time Ledgepad opens on it."
                : "Ledgepad runs on this device only: notes are kept in iCloud as a backup, files stay on this device. Open Ledgepad on another device with the same iCloud account and files sync too.")
        }
        .onAppear {
            name = devices.hasCustomName ? devices.thisDevice.name : ""
        }
    }

    private var nameLabel: String {
        switch devices.thisDevice.kind {
        case .mac: String(localized: "Name of this Mac")
        case .iPhone: String(localized: "Name of this iPhone")
        case .iPad: String(localized: "Name of this iPad")
        }
    }

    private func footnote(_ text: LocalizedStringKey) -> some View {
        Text(text)
            #if os(macOS)
            .font(.caption)
            .foregroundStyle(.secondary)
            #endif
    }
}

private struct DeviceRow: View {
    let device: LedgepadDevice
    let isThisDevice: Bool
    /// Mac: a button in the row (the iPhone swipes to delete).
    var remove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: device.kind.symbolName)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name.isEmpty ? String(localized: "Unnamed device") : device.name)
                Group {
                    if isThisDevice {
                        Text("This device · \(device.system)")
                    } else {
                        Text("\(device.system) · last used \(device.lastSeenAt, format: .relative(presentation: .named))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if let remove {
                Spacer()
                Button("Remove", action: remove)
            }
        }
        .padding(.vertical, 2)
    }
}
