import CloudKit
import Foundation
import Testing

@MainActor
struct DeviceRegistryTests {
    private let mac = DeviceRegistry.Current(name: "Studio", kind: .mac, system: "macOS 26.1")

    private func freshDefaults() -> UserDefaults {
        let name = "DeviceRegistryTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func record(of id: UUID, name: String, kind: String = "iPhone", lastSeen: Date) -> CKRecord {
        let record = CKRecord(recordType: DeviceRegistry.recordType, recordID: TabSync.recordID(id))
        record.encryptedValues["deviceName"] = name
        record["deviceKind"] = kind
        record["system"] = "iOS 26.2"
        record["lastSeenAt"] = lastSeen
        return record
    }

    @Test func aNewDeviceIsAloneAndWantsToBeSaved() {
        let devices = DeviceRegistry(defaults: freshDefaults(), current: mac)
        #expect(devices.thisDevice.name == "Studio")
        #expect(devices.thisDevice.kind == .mac)
        #expect(!devices.hasOtherDevices)
        #expect(devices.needsSave)
        #expect(devices.devices.count == 1)
    }

    @Test func anotherDeviceFromICloudCounts() {
        let devices = DeviceRegistry(defaults: freshDefaults(), current: mac)
        let phone = UUID()
        devices.cloudChanged(record(of: phone, name: "Sam's iPhone", lastSeen: Date()))
        #expect(devices.hasOtherDevices)
        #expect(devices.devices.map(\.name) == ["Studio", "Sam's iPhone"])
        #expect(devices.devices.last?.kind == .iPhone)
    }

    @Test func aDeviceNotUsedForAMonthStopsCounting() {
        let devices = DeviceRegistry(defaults: freshDefaults(), current: mac)
        devices.cloudChanged(record(of: UUID(), name: "Old iPad", kind: "iPad", lastSeen: Date().addingTimeInterval(-31 * 24 * 60 * 60)))
        #expect(!devices.hasOtherDevices)
        #expect(devices.devices.count == 2) // still listed, to be removed
    }

    @Test func removingADeviceDeletesItsRecordAndItComesBackWhenUsed() {
        let devices = DeviceRegistry(defaults: freshDefaults(), current: mac)
        var removed: [UUID] = []
        devices.onRemove = { removed.append($0) }
        let phone = UUID()
        devices.cloudChanged(record(of: phone, name: "iPhone", lastSeen: Date()))
        devices.remove(phone)
        #expect(removed == [phone])
        #expect(!devices.hasOtherDevices)
        devices.remove(devices.thisDevice.id) // this device can't be removed
        #expect(removed == [phone])
        devices.cloudChanged(record(of: phone, name: "iPhone", lastSeen: Date()))
        #expect(devices.hasOtherDevices)
    }

    @Test func savedStateSurvivesARelaunch() {
        let defaults = freshDefaults()
        let first = DeviceRegistry(defaults: defaults, current: mac)
        let (saved, version) = first.recordToSave()
        first.cloudSaved(TabSync.systemFields(of: saved), version: version)
        first.cloudChanged(record(of: UUID(), name: "iPhone", lastSeen: Date()))
        #expect(!first.needsSave)

        let second = DeviceRegistry(defaults: defaults, current: mac)
        #expect(second.thisDevice.id == first.thisDevice.id)
        #expect(second.hasOtherDevices)
        #expect(!second.needsSave)
    }

    @Test func renamingAndASystemUpdateAreSavedAgain() {
        let defaults = freshDefaults()
        let devices = DeviceRegistry(defaults: defaults, current: mac)
        let (saved, version) = devices.recordToSave()
        devices.cloudSaved(TabSync.systemFields(of: saved), version: version)
        var saves = 0
        devices.onSaveNeeded = { saves += 1 }

        devices.rename("  Desk Mac ")
        #expect(devices.thisDevice.name == "Desk Mac")
        #expect(devices.needsSave)
        #expect(saves == 1)
        #expect(devices.recordToSave().record.encryptedValues["deviceName"] as? String == "Desk Mac")

        devices.rename("")
        #expect(devices.thisDevice.name == "Studio") // back to the system's name

        var updated = mac
        updated.system = "macOS 26.2"
        let relaunched = DeviceRegistry(defaults: defaults, current: updated)
        #expect(relaunched.thisDevice.system == "macOS 26.2")
        #expect(relaunched.needsSave)
    }

    @Test func lastUseIsSavedAtMostHourly() {
        let start = Date()
        let devices = DeviceRegistry(defaults: freshDefaults(), current: mac, now: start)
        let (saved, version) = devices.recordToSave()
        devices.cloudSaved(TabSync.systemFields(of: saved), version: version)
        devices.noteActive(now: start.addingTimeInterval(10 * 60))
        #expect(!devices.needsSave)
        devices.noteActive(now: start.addingTimeInterval(61 * 60))
        #expect(devices.needsSave)
    }

    @Test func thisDeviceRemovedElsewhereIsListedAgain() {
        let devices = DeviceRegistry(defaults: freshDefaults(), current: mac)
        let (saved, version) = devices.recordToSave()
        devices.cloudSaved(TabSync.systemFields(of: saved), version: version)
        var saves = 0
        devices.onSaveNeeded = { saves += 1 }
        devices.cloudDeleted(devices.thisDevice.id)
        #expect(devices.needsSave)
        #expect(saves == 1)
    }

    @Test func theShareExtensionLearnsWhetherToUpload() {
        let shared = freshDefaults()
        let devices = DeviceRegistry(defaults: freshDefaults(), sharedDefaults: shared, current: mac)
        #expect(shared.object(forKey: SharedInbox.hasOtherDevicesKey) as? Bool == false)
        devices.cloudChanged(record(of: UUID(), name: "iPhone", lastSeen: Date()))
        #expect(shared.object(forKey: SharedInbox.hasOtherDevicesKey) as? Bool == true)
    }
}
