#if DEBUG
import CloudKit
import Foundation

/// Debug-only helper: creates the record types of `TabSync` (Tab, File, Device) in the CloudKit **Development** environment,
/// so the schema can be reviewed and then deployed to Production in the CloudKit Console.
///
/// Run once from a signed Debug build:
///     Ledgepad.app/Contents/MacOS/Ledgepad -LedgepadInitializeCloudKitSchema YES
/// The app saves one sample record with every field, deletes it again, prints the result and quits.
enum CloudKitSchemaInitializer {
    static let launchArgument = "LedgepadInitializeCloudKitSchema"

    enum Failure: LocalizedError {
        case noContainerIdentifier

        var errorDescription: String? { "No CloudKit container identifier in Info.plist." }
    }

    static var isRequested: Bool {
        UserDefaults.standard.bool(forKey: launchArgument)
    }

    static func run() throws {
        guard let containerIdentifier = Persistence.cloudKitContainerIdentifier else { throw Failure.noContainerIdentifier }
        let database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
        let record = CKRecord(recordType: TabSync.recordType, recordID: CKRecord.ID(recordName: "schema", zoneID: TabSync.zoneID))
        record.encryptedValues["content"] = "schema"
        record["createdAt"] = Date()
        record["sortIndex"] = 0.0
        record["closedAt"] = Date()

        try wait { done in
            database.save(CKRecordZone(zoneID: TabSync.zoneID)) { _, error in done(error) }
        }
        try wait { done in
            database.save(record) { _, error in done(error) }
        }
        try wait { done in
            database.delete(withRecordID: record.recordID) { _, error in done(error) }
        }

        // Files section: a file with its contents and a thumbnail.
        let sample = FileManager.default.temporaryDirectory.appendingPathComponent("schema.txt")
        try Data("schema".utf8).write(to: sample)
        defer { try? FileManager.default.removeItem(at: sample) }
        let file = CKRecord(recordType: FileTransfers.recordType, recordID: CKRecord.ID(recordName: "schema-file", zoneID: TabSync.zoneID))
        file.encryptedValues["name"] = "schema.txt"
        file["typeIdentifier"] = "public.plain-text"
        file["size"] = Int64(6)
        file["createdAt"] = Date()
        file["asset"] = CKAsset(fileURL: sample)
        file["thumbnail"] = CKAsset(fileURL: sample)
        try wait { done in
            database.save(file) { _, error in done(error) }
        }
        try wait { done in
            database.delete(withRecordID: file.recordID) { _, error in done(error) }
        }

        // Device list.
        let device = CKRecord(recordType: DeviceRegistry.recordType, recordID: CKRecord.ID(recordName: "schema-device", zoneID: TabSync.zoneID))
        device.encryptedValues["deviceName"] = "schema"
        device["deviceKind"] = "mac"
        device["system"] = "macOS"
        device["lastSeenAt"] = Date()
        device["createdAt"] = Date()
        try wait { done in
            database.save(device) { _, error in done(error) }
        }
        try wait { done in
            database.delete(withRecordID: device.recordID) { _, error in done(error) }
        }
    }

    private static func wait(_ operation: (@escaping (Error?) -> Void) -> Void) throws {
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Error?
        operation { error in
            result = error
            semaphore.signal()
        }
        semaphore.wait()
        if let result { throw result }
    }
}
#endif
