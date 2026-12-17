import CloudKit
import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

/// A device Ledgepad runs on. Each device saves one record about itself in iCloud (record type
/// "Device", zone "Tabs"), so every device knows the others (Settings › Devices).
struct LedgepadDevice: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case mac, iPhone, iPad

        var symbolName: String {
            switch self {
            case .mac: "laptopcomputer"
            case .iPhone: "iphone"
            case .iPad: "ipad"
            }
        }
    }

    let id: UUID
    var name: String
    var kind: Kind
    /// For example "macOS 26.1" or "iOS 26.2".
    var system: String
    var lastSeenAt: Date
    var createdAt: Date
    /// System fields of the record in iCloud (`nil`: not saved there yet).
    var systemFields: Data?
}

/// This device and the other devices of the same iCloud account.
///
/// Sync depends on it: with no other device in use (none seen within `inUseWindow`), notes still go to
/// iCloud (a backup, and everything is there when a second device starts), but files are not uploaded
/// and changes are fetched rarely. When another device shows up, held-back files are uploaded.
@MainActor
@Observable
final class DeviceRegistry {
    nonisolated static let recordType = "Device"
    /// A device not seen for this long no longer counts (one that is gone stops counting by itself).
    static let inUseWindow: TimeInterval = 30 * 24 * 60 * 60
    /// The last use of this device is written to iCloud at most this often.
    static let lastSeenInterval: TimeInterval = 60 * 60
    /// The fields of a device record (fetched with the changes).
    nonisolated static let fieldKeys: [CKRecord.FieldKey] = ["deviceName", "deviceKind", "system", "lastSeenAt"]

    private(set) var thisDevice: LedgepadDevice
    private(set) var others: [LedgepadDevice]

    /// This device's record has changed since it was last saved.
    var needsSave: Bool { version != savedVersion || thisDevice.systemFields == nil }

    /// This device first, then the others, the most recently used first.
    var devices: [LedgepadDevice] { [thisDevice] + others.sorted { $0.lastSeenAt > $1.lastSeenAt } }

    var hasOtherDevices: Bool {
        others.contains { Date().timeIntervalSince($0.lastSeenAt) < Self.inUseWindow }
    }

    /// The name was set in the device list (otherwise the system's name of the device is used).
    var hasCustomName: Bool { defaults.string(forKey: Keys.customName) != nil }

    /// This device's record needs saving (renamed, used again).
    @ObservationIgnored var onSaveNeeded: (() -> Void)?
    /// A device was removed from the list: its record is deleted in iCloud.
    @ObservationIgnored var onRemove: ((UUID) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    /// Read by the share extension (iPhone): it uploads only when there is another device.
    @ObservationIgnored private let sharedDefaults: UserDefaults?
    @ObservationIgnored private let current: Current
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var savedVersion = 0

    /// What the system says about this device.
    struct Current {
        var name: String
        var kind: LedgepadDevice.Kind
        var system: String
    }

    private enum Keys {
        static let state = "DeviceRegistry"
        static let customName = "DeviceRegistryName"
    }

    private struct State: Codable {
        var thisDevice: LedgepadDevice
        var others: [LedgepadDevice]
    }

    init(defaults: UserDefaults = .standard, sharedDefaults: UserDefaults? = nil, current: Current? = nil, now: Date = Date()) {
        let current = current ?? Self.current
        self.defaults = defaults
        self.sharedDefaults = sharedDefaults
        self.current = current
        let stored = defaults.data(forKey: Keys.state).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        let name = defaults.string(forKey: Keys.customName) ?? current.name
        var device = stored?.thisDevice
            ?? LedgepadDevice(id: UUID(), name: name, kind: current.kind, system: current.system, lastSeenAt: now, createdAt: now)
        if device.name != name || device.kind != current.kind || device.system != current.system {
            device.name = name
            device.kind = current.kind
            device.system = current.system
            version += 1 // an update of the system, or renamed in the system's settings
        }
        thisDevice = device
        others = stored?.others ?? []
        write()
    }

    // MARK: - This device

    /// The app is in use: the last use is saved again if the saved one is older than `lastSeenInterval`.
    func noteActive(now: Date = Date()) {
        guard now.timeIntervalSince(thisDevice.lastSeenAt) >= Self.lastSeenInterval else { return }
        thisDevice.lastSeenAt = now
        changed()
    }

    /// An empty name goes back to the system's name of the device.
    func rename(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: Keys.customName)
        } else {
            defaults.set(trimmed, forKey: Keys.customName)
        }
        let newName = trimmed.isEmpty ? current.name : trimmed
        guard newName != thisDevice.name else { return }
        thisDevice.name = newName
        changed()
    }

    private func changed() {
        version += 1
        write()
        onSaveNeeded?()
    }

    // MARK: - Other devices

    /// Removes an old device from the list (and from iCloud). One still in use comes back the next
    /// time Ledgepad opens on it.
    func remove(_ id: UUID) {
        guard id != thisDevice.id, others.contains(where: { $0.id == id }) else { return }
        others.removeAll { $0.id == id }
        write()
        onRemove?(id)
    }

    // MARK: - iCloud

    /// This device's record, to be saved (the `version` goes along to `cloudSaved`).
    func recordToSave() -> (record: CKRecord, version: Int) {
        let record = thisDevice.systemFields.flatMap(TabSync.record(systemFields:))
            ?? CKRecord(recordType: Self.recordType, recordID: TabSync.recordID(thisDevice.id))
        record.encryptedValues["deviceName"] = thisDevice.name
        record["deviceKind"] = thisDevice.kind.rawValue
        record["system"] = thisDevice.system
        record["lastSeenAt"] = thisDevice.lastSeenAt
        record["createdAt"] = thisDevice.createdAt
        return (record, version)
    }

    func cloudSaved(_ systemFields: Data, version saved: Int) {
        thisDevice.systemFields = systemFields
        savedVersion = saved
        write()
    }

    /// Saving was refused: `server` is iCloud's version (saved again on top of it), `nil` if the record
    /// is gone there (saved as a new one).
    func saveRefused(server: CKRecord?) {
        thisDevice.systemFields = server.map(TabSync.systemFields(of:))
        write()
    }

    /// The version tag of a device record as this device last saw it.
    func knownTag(of id: UUID) -> String? {
        let device = id == thisDevice.id ? thisDevice : others.first { $0.id == id }
        return device?.systemFields.flatMap(TabSync.record(systemFields:))?.recordChangeTag
    }

    func cloudChanged(_ record: CKRecord) {
        guard let id = UUID(uuidString: record.recordID.recordName) else { return }
        if id == thisDevice.id {
            // Saved here; what this device knows about itself is newer anyway.
            thisDevice.systemFields = TabSync.systemFields(of: record)
            write()
            return
        }
        let device = LedgepadDevice(
            id: id,
            name: record.encryptedValues["deviceName"] as? String ?? "",
            kind: (record["deviceKind"] as? String).flatMap(LedgepadDevice.Kind.init) ?? .mac,
            system: record["system"] as? String ?? "",
            lastSeenAt: record["lastSeenAt"] as? Date ?? record.modificationDate ?? Date(),
            createdAt: record["createdAt"] as? Date ?? record.creationDate ?? Date(),
            systemFields: TabSync.systemFields(of: record)
        )
        if let index = others.firstIndex(where: { $0.id == id }) {
            others[index] = device
        } else {
            others.append(device)
        }
        write()
    }

    func cloudDeleted(_ id: UUID) {
        if id == thisDevice.id {
            // Removed on another device, but this one is in use: it is listed again.
            thisDevice.systemFields = nil
            write()
            onSaveNeeded?()
        } else {
            others.removeAll { $0.id == id }
            write()
        }
    }

    /// Another iCloud account, or the data in iCloud was deleted: the list starts over.
    func forgetCloudState() {
        others = []
        thisDevice.systemFields = nil
        write()
    }

    private func write() {
        let state = State(thisDevice: thisDevice, others: others)
        defaults.set(try? JSONEncoder().encode(state), forKey: Keys.state)
        sharedDefaults?.set(hasOtherDevices, forKey: SharedInbox.hasOtherDevicesKey)
    }

    // MARK: - The system's view of this device

    static var current: Current {
        #if os(iOS)
        let device = UIDevice.current
        let kind: LedgepadDevice.Kind = device.userInterfaceIdiom == .pad ? .iPad : .iPhone
        // Without a special entitlement iOS only says "iPhone" or "iPad"; the name can be changed in the list.
        return Current(name: device.name, kind: kind, system: "\(device.systemName) \(device.systemVersion)")
        #else
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let number = version.patchVersion == 0
            ? "\(version.majorVersion).\(version.minorVersion)"
            : "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        return Current(name: Host.current().localizedName ?? "Mac", kind: .mac, system: "macOS \(number)")
        #endif
    }
}
