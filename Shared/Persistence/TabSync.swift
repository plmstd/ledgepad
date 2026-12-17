import CloudKit
import Foundation
import Observation

/// Keeps the tabs in sync with the private iCloud database: one record per tab (text, position, closed
/// date) in the zone "Tabs". The files of the Files section live in the same zone (record type "File");
/// their contents are uploaded and downloaded by `FileTransfers`.
///
/// Saving is conditional: a save goes through only if the record in iCloud is still the version this
/// device last saw. If another device saved in between, iCloud refuses and sends its version along;
/// the store merges it with what was changed here (`TabStore.cloudChanged`) and the result is saved
/// again. iCloud always has the one current version, so all devices end up with the same text.
///
/// Changes from the other devices are fetched at launch, when the app comes to the front (Mac: the
/// window is shown), on ⌘R, and while the app is in use: every `fastPollInterval` while another
/// device is in use too (it saved something within `otherDeviceWindow`), otherwise every
/// `slowPollInterval`, and only every `alonePollInterval` while Ledgepad runs on no other device
/// (`DeviceRegistry`). Then files are not uploaded either; they are as soon as another device shows
/// up. Without another device around, what was typed is also sent less often (`aloneSendDelay`), and
/// right away when the app goes to the background or the window closes. Nothing is fetched in the
/// background or with the window hidden. Sending and fetching never run at the same time.
@MainActor
@Observable
final class TabSync {
    nonisolated static let zoneID = CKRecordZone.ID(zoneName: "Tabs", ownerName: CKCurrentUserDefaultName)
    nonisolated static let recordType = "Tab"
    static let fastPollInterval: TimeInterval = 2
    static let slowPollInterval: TimeInterval = 30
    static let alonePollInterval: TimeInterval = 5 * 60
    static let aloneSendDelay: Duration = .seconds(10)
    /// Another device counts as in use for this long after it saved something.
    static let otherDeviceWindow: TimeInterval = 10 * 60
    /// Records per save request (CloudKit allows 400 and 2 MB).
    static let batchSize = 20

    /// A sync started with `syncNow` is underway (the sync button turns while it is).
    private(set) var isSyncingNow = false

    @ObservationIgnored private let container: CKContainer
    @ObservationIgnored private let database: CKDatabase
    @ObservationIgnored private let store: TabStore
    /// Where the change token and the pending deletions are kept.
    @ObservationIgnored private let defaults: UserDefaults
    /// The Files section (`nil` where it isn't shown yet); its records live in the same zone.
    @ObservationIgnored private let files: FileStore?
    @ObservationIgnored private let transfers: FileTransfers?
    /// This device and the others (`nil`: not known, everything syncs as if there were others).
    @ObservationIgnored let devices: DeviceRegistry?
    @ObservationIgnored private var needsAccountCheck = true
    @ObservationIgnored private var needsSend = false
    @ObservationIgnored private var needsFetch = false
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var accountObserver: NSObjectProtocol?
    @ObservationIgnored private var lastFailure: String?
    @ObservationIgnored private var lastFetchAt: Date = .distantPast
    @ObservationIgnored private var delayedSend: Task<Void, Never>?
    /// When another device last saved something (iCloud's time of that save).
    @ObservationIgnored private var otherDeviceActiveAt: Date = .distantPast

    private var isOtherDeviceActive: Bool {
        Date().timeIntervalSince(otherDeviceActiveAt) < Self.otherDeviceWindow
    }

    /// Ledgepad runs on another device too (or one that is not listed yet, an older version, just
    /// saved something): files are uploaded.
    var uploadsFiles: Bool {
        (devices?.hasOtherDevices ?? true) || isOtherDeviceActive
    }

    /// Tabs and files deleted here that iCloud still has.
    private var deletedTabs: Set<UUID> {
        get { Set((defaults.stringArray(forKey: "TabSyncDeleted") ?? []).compactMap(UUID.init)) }
        set { defaults.set(newValue.map(\.uuidString), forKey: "TabSyncDeleted") }
    }

    /// Where the last fetch ended (iCloud then only sends what changed since).
    private var changeToken: CKServerChangeToken? {
        get {
            defaults.data(forKey: "TabSyncChangeToken")
                .flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
        }
        set {
            let data = newValue.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
            defaults.set(data, forKey: "TabSyncChangeToken")
        }
    }

    init(containerIdentifier: String, store: TabStore, files: FileStore? = nil, devices: DeviceRegistry? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.devices = devices
        container = CKContainer(identifier: containerIdentifier)
        let database = container.privateCloudDatabase
        self.database = database
        self.store = store
        self.files = files
        let transfers = files.map { FileTransfers(database: database, files: $0) }
        self.transfers = transfers
        files?.onAdd = { transfers?.schedule() }
        files?.onDownloadRequest = { transfers?.requestDownload(of: $0) }
        files?.onDelete = { [weak self] id in
            guard let self else { return }
            deletedTabs.insert(id)
            needsSend = true
            run()
        }
        store.onSave = { [weak self] deleted in
            guard let self else { return }
            if !deleted.isEmpty { deletedTabs.formUnion(deleted) }
            if isOtherDeviceActive {
                needsSend = true
                run()
            } else {
                sendLater()
            }
        }
        transfers?.uploadsAllowed = { [weak self] in self?.uploadsFiles ?? true }
        devices?.onSaveNeeded = { [weak self] in
            self?.needsSend = true
            self?.run()
        }
        devices?.onRemove = { [weak self] id in
            guard let self else { return }
            deletedTabs.insert(id)
            needsSend = true
            run()
        }
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.needsAccountCheck = true
                self?.run()
            }
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        SyncLog.write("launch: version \(version)")
        // Versions without Files skipped File records while fetching, but the change token moved on
        // past them: start over once, so files added from other devices before this update show up.
        if files != nil, !defaults.bool(forKey: "TabSyncFetchesFiles") {
            changeToken = nil
            defaults.set(true, forKey: "TabSyncFetchesFiles")
        }
        // The same for the device records (versions before the device list skipped them).
        if devices != nil, !defaults.bool(forKey: "TabSyncFetchesDevices") {
            changeToken = nil
            defaults.set(true, forKey: "TabSyncFetchesDevices")
        }
        if let devices { SyncLog.write(devices.hasOtherDevices ? "\(devices.others.count) other device(s)" : "no other device: files stay here") }
        // First fetch, then send what is not in iCloud yet (after an update to this version: everything).
        needsFetch = true
        needsSend = true
        run()
    }

    /// Active: the app is in front (Mac: the window can be seen). Fetches right away, then regularly.
    /// Inactive: sends what is left, then stops fetching.
    func setActive(_ active: Bool) {
        if active {
            guard pollTask == nil else { return }
            devices?.noteActive()
            needsFetch = true
            run()
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(Self.fastPollInterval))
                    guard let self else { return }
                    let interval = isOtherDeviceActive ? Self.fastPollInterval
                        : uploadsFiles ? Self.slowPollInterval : Self.alonePollInterval
                    guard Date().timeIntervalSince(lastFetchAt) >= interval - 0.5 else { continue }
                    needsFetch = true
                    needsSend = true // also retries what could not be sent before (offline)
                    run()
                }
            }
        } else {
            pollTask?.cancel()
            pollTask = nil
            needsSend = true
            run()
        }
    }

    /// Saves what was just typed, sends it and fetches right away (Mac: View › Sync Now, ⌘R;
    /// iPhone: the sync button).
    func syncNow() {
        SyncLog.write("sync now")
        isSyncingNow = true
        store.saveNow()
        needsFetch = true
        needsSend = true
        run()
    }

    /// Sends what is not in iCloud yet and waits until it is done, uploads of files included
    /// (iOS, going to the background).
    func sendNow() async {
        needsSend = true
        run()
        await running?.value
        await transfers?.waitUntilIdle()
    }

    /// Without another device around, edits are collected and sent together.
    private func sendLater() {
        guard delayedSend == nil else { return }
        delayedSend = Task { [weak self] in
            try? await Task.sleep(for: Self.aloneSendDelay)
            guard let self else { return }
            delayedSend = nil
            needsSend = true
            run()
        }
    }

    /// Another device saved this record (and not too long ago): fetch and send without delay for a while.
    private func noteChange(by record: CKRecord, knownTag: String?) {
        guard record.recordChangeTag != knownTag, let modified = record.modificationDate,
              Date().timeIntervalSince(modified) < Self.otherDeviceWindow else { return }
        if !isOtherDeviceActive { SyncLog.write("another device is in use: fetching every \(Int(Self.fastPollInterval)) s") }
        otherDeviceActiveAt = max(otherDeviceActiveAt, modified)
    }

    private func run() {
        guard running == nil else { return }
        running = Task {
            while needsAccountCheck || needsFetch || needsSend {
                if needsAccountCheck {
                    needsAccountCheck = false
                    await checkAccount()
                }
                if needsFetch {
                    needsFetch = false
                    await fetch()
                }
                if needsSend {
                    needsSend = false
                    await send()
                    transfers?.schedule() // also retries what failed for now (offline)
                }
            }
            running = nil
            isSyncingNow = false
        }
    }

    /// Signed in with another iCloud account: everything is fetched and saved again.
    private func checkAccount() async {
        guard let user = try? await container.userRecordID().recordName else { return }
        let previous = defaults.string(forKey: "TabSyncUser")
        defaults.set(user, forKey: "TabSyncUser")
        guard let previous, previous != user else { return }
        SyncLog.write("other iCloud account: starting over")
        changeToken = nil
        store.forgetCloudState()
        files?.forgetCloudState()
        devices?.forgetCloudState()
        needsFetch = true
    }

    // MARK: - Fetching

    private func fetch() async {
        lastFetchAt = Date()
        let uploadedFiles = uploadsFiles
        defer {
            // Another device showed up: the files held back so far go up now.
            if !uploadedFiles, uploadsFiles {
                SyncLog.write("another device: uploading files")
                transfers?.schedule()
            }
        }
        do {
            var moreComing = true
            while moreComing {
                // The contents of files are left out: they load separately, with progress (`FileTransfers`).
                let changes = try await database.recordZoneChanges(
                    inZoneWith: Self.zoneID, since: changeToken, desiredKeys: Self.fetchedKeys
                )
                for (recordID, result) in changes.modificationResultsByID {
                    guard let id = UUID(uuidString: recordID.recordName), case let .success(modification) = result else { continue }
                    let record = modification.record
                    switch record.recordType {
                    case Self.recordType:
                        noteChange(by: record, knownTag: knownTag(of: id))
                        store.cloudChanged(id, to: Self.cloudTab(record))
                        // Deleted here, but another device has changed it since: it stays (with that text).
                        deletedTabs.remove(id)
                    case FileTransfers.recordType:
                        // Files never change: one deleted here stays deleted.
                        guard let files, !deletedTabs.contains(id) else { continue }
                        noteChange(by: record, knownTag: files.file(withID: id)?.systemFields.flatMap(Self.record(systemFields:))?.recordChangeTag)
                        files.cloudChanged(Self.stashedFile(record), thumbnail: (record["thumbnail"] as? CKAsset)?.fileURL)
                    case DeviceRegistry.recordType:
                        guard let devices else { continue }
                        noteChange(by: record, knownTag: devices.knownTag(of: id))
                        devices.cloudChanged(record)
                        deletedTabs.remove(id) // removed here, but still in use: it stays
                    default:
                        continue
                    }
                }
                for deletion in changes.deletions {
                    guard let id = UUID(uuidString: deletion.recordID.recordName) else { continue }
                    if deletion.recordType == FileTransfers.recordType {
                        files?.cloudDeleted(id)
                    } else if deletion.recordType == DeviceRegistry.recordType {
                        devices?.cloudDeleted(id)
                    } else {
                        store.cloudDeleted(id)
                    }
                    deletedTabs.remove(id)
                }
                if !changes.modificationResultsByID.isEmpty || !changes.deletions.isEmpty {
                    SyncLog.write("fetched \(changes.modificationResultsByID.count) changed, \(changes.deletions.count) deleted")
                }
                changeToken = changes.changeToken
                moreComing = changes.moreComing
            }
        } catch let error as CKError where error.code == .changeTokenExpired {
            changeToken = nil
            needsFetch = true
        } catch let error as CKError where error.code == .zoneNotFound {
            // Not created yet (first device), or the data in iCloud was deleted.
            if await createZone() {
                changeToken = nil
                store.forgetCloudState()
                files?.forgetCloudState()
                devices?.forgetCloudState()
            }
        } catch {
            logFailure("fetch failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Sending

    private func send() async {
        let unsynced = store.unsyncedTabIDs()
        let saving = unsynced.prefix(Self.batchSize)
        let deleting = deletedTabs.subtracting(unsynced).prefix(Self.batchSize)
        let device = devices?.needsSave == true ? devices?.recordToSave() : nil
        guard !saving.isEmpty || !deleting.isEmpty || device != nil else { return }

        var sent: [CKRecord.ID: CloudTab] = [:]
        var records: [CKRecord] = []
        for id in saving {
            guard let values = store.cloudValues(of: id) else { continue }
            let record = values.systemFields.flatMap(Self.record(systemFields:))
                ?? CKRecord(recordType: Self.recordType, recordID: Self.recordID(id))
            record.encryptedValues["content"] = values.content
            record["createdAt"] = values.createdAt
            record["sortIndex"] = values.sortIndex
            record["closedAt"] = values.closedAt
            sent[record.recordID] = values
            records.append(record)
        }
        if let device { records.append(device.record) }

        do {
            let (saveResults, deleteResults) = try await database.modifyRecords(
                saving: records, deleting: deleting.map(Self.recordID),
                savePolicy: .ifServerRecordUnchanged, atomically: false
            )
            for (recordID, result) in saveResults {
                guard let id = UUID(uuidString: recordID.recordName) else { continue }
                if let device, recordID == device.record.recordID {
                    devicesSaved(result, version: device.version)
                    continue
                }
                switch result {
                case let .success(record):
                    guard var saved = sent[recordID] else { continue }
                    saved.systemFields = Self.systemFields(of: record)
                    store.cloudSaved(id, as: saved)
                case let .failure(error):
                    await handleSaveError(error, for: id)
                }
            }
            for (recordID, result) in deleteResults {
                guard let id = UUID(uuidString: recordID.recordName) else { continue }
                if case let .failure(error) = result, (error as? CKError)?.code != .unknownItem { continue }
                deletedTabs.remove(id)
            }
        } catch let error as CKError where error.code == .zoneNotFound {
            if await createZone() { needsSend = true }
        } catch {
            logFailure("send failed: \(error.localizedDescription)")
        }
    }

    private func devicesSaved(_ result: Result<CKRecord, Error>, version: Int) {
        guard let devices else { return }
        switch result {
        case let .success(record):
            devices.cloudSaved(Self.systemFields(of: record), version: version)
        case let .failure(error as CKError) where error.code == .serverRecordChanged:
            devices.saveRefused(server: error.serverRecord)
            needsSend = true
        case let .failure(error as CKError) where error.code == .unknownItem:
            devices.saveRefused(server: nil)
            needsSend = true
        case let .failure(error):
            logFailure("this device: save failed: \(error.localizedDescription)")
        }
    }

    private func handleSaveError(_ error: Error, for id: UUID) async {
        switch (error as? CKError)?.code {
        case .serverRecordChanged:
            // Another device saved first: merge its version; the result is sent again.
            guard let server = (error as? CKError)?.serverRecord else { return }
            SyncLog.write("tab \(id.uuidString.prefix(4)): another device saved first, merging")
            noteChange(by: server, knownTag: nil)
            store.cloudChanged(id, to: Self.cloudTab(server))
        case .unknownItem:
            // Deleted in iCloud in the meantime: save it as a new record.
            store.forgetCloudState(of: id)
        case .zoneNotFound:
            if await createZone() { needsSend = true }
        default:
            logFailure("tab \(id.uuidString.prefix(4)): save failed: \(error.localizedDescription)")
        }
    }

    /// Writes a failure to the log once, not again every 2 seconds while it lasts (offline, no account).
    private func logFailure(_ message: String) {
        guard message != lastFailure else { return }
        lastFailure = message
        SyncLog.write(message)
    }

    private func createZone() async -> Bool {
        do {
            _ = try await database.save(CKRecordZone(zoneID: Self.zoneID))
            SyncLog.write("created the zone in iCloud")
            return true
        } catch {
            SyncLog.write("could not create the zone: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Records

    /// The version tag of the record as this device last saw it.
    private func knownTag(of id: UUID) -> String? {
        store.cloudValues(of: id)?.systemFields.flatMap(Self.record(systemFields:))?.recordChangeTag
    }

    /// Fields fetched with the changes: everything except the contents of files.
    nonisolated static let fetchedKeys: [CKRecord.FieldKey] = [
        "content", "createdAt", "sortIndex", "closedAt", // tabs
        "name", "typeIdentifier", "size", "thumbnail", // files ("createdAt" too)
    ] + DeviceRegistry.fieldKeys // devices

    nonisolated static func recordID(_ id: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: id.uuidString, zoneID: zoneID)
    }

    private static func cloudTab(_ record: CKRecord) -> CloudTab {
        CloudTab(
            content: record.encryptedValues["content"] as? String ?? "",
            createdAt: record["createdAt"] as? Date ?? Date(),
            sortIndex: record["sortIndex"] as? Double ?? 0,
            closedAt: record["closedAt"] as? Date,
            systemFields: systemFields(of: record)
        )
    }

    private static func stashedFile(_ record: CKRecord) -> StashedFile {
        let id = UUID(uuidString: record.recordID.recordName) ?? UUID()
        let name = record.encryptedValues["name"] as? String ?? "File"
        return StashedFile(
            id: id,
            name: FileStore.safeName(name),
            typeIdentifier: record["typeIdentifier"] as? String ?? "public.data",
            size: record["size"] as? Int64 ?? 0,
            createdAt: record["createdAt"] as? Date ?? record.creationDate ?? Date(),
            systemFields: systemFields(of: record),
            hasThumbnail: false
        )
    }

    nonisolated static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    nonisolated static func record(systemFields: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: systemFields) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }
}
