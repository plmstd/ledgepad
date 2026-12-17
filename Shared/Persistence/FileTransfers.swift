import CloudKit
import Foundation

/// Uploads and downloads the contents of files (Files section), one at a time, with progress.
///
/// Runs next to `TabSync`'s loop, not in it, so a long video upload doesn't hold up the text. Files
/// are only added or deleted, never changed: a file record is saved once and never conflicts.
/// Small files load on every device by themselves (`FileStore.automaticDownloadLimit`), larger ones
/// when tapped. Failed uploads and downloads that may work later (offline) are tried again with
/// the next `schedule()`.
@MainActor
final class FileTransfers {
    nonisolated static let recordType = "File"

    private let database: CKDatabase
    private let files: FileStore
    /// Off while no other device uses Ledgepad: files then stay on this device (`DeviceRegistry`).
    var uploadsAllowed: () -> Bool = { true }
    private var running: Task<Void, Never>?
    /// Downloads asked for by a tap (before the automatic ones).
    private var requested: [UUID] = []
    /// Tried in the current run (a file that fails for now is not tried again right away).
    private var attempted: Set<UUID> = []

    init(database: CKDatabase, files: FileStore) {
        self.database = database
        self.files = files
    }

    /// Uploads what is new here and downloads what is missing.
    func schedule() {
        guard running == nil else { return }
        attempted = []
        running = Task {
            while let job = nextJob() {
                attempted.insert(job.file.id)
                switch job {
                case let .upload(file): await upload(file)
                case let .download(file): await download(file)
                }
            }
            running = nil
        }
    }

    func requestDownload(of id: UUID) {
        requested.removeAll { $0 == id }
        requested.insert(id, at: 0)
        attempted.remove(id)
        schedule()
    }

    /// Waits until the running transfers are done (iOS, going to the background).
    func waitUntilIdle() async {
        await running?.value
    }

    private enum Job {
        case upload(StashedFile)
        case download(StashedFile)
        var file: StashedFile {
            switch self {
            case let .upload(file), let .download(file): file
            }
        }
    }

    private func nextJob() -> Job? {
        while let id = requested.first {
            requested.removeFirst()
            if let file = files.file(withID: id), file.isInCloud, files.localURL(of: id) == nil {
                return .download(file)
            }
        }
        if uploadsAllowed(), let file = files.filesToUpload().first(where: { !attempted.contains($0.id) }) {
            return .upload(file)
        }
        if let file = files.filesToDownloadAutomatically().first(where: { !attempted.contains($0.id) }) {
            return .download(file)
        }
        return nil
    }

    // MARK: - Upload

    private func upload(_ file: StashedFile) async {
        guard let url = files.localURL(of: file.id) else { return }
        let id = file.id
        let record = CKRecord(recordType: Self.recordType, recordID: TabSync.recordID(id))
        record.encryptedValues["name"] = file.name
        record["typeIdentifier"] = file.typeIdentifier
        record["size"] = file.size
        record["createdAt"] = file.createdAt
        record["asset"] = CKAsset(fileURL: url)
        if let thumbnail = files.thumbnailURL(of: id) {
            record["thumbnail"] = CKAsset(fileURL: thumbnail)
        }

        files.setUploadProgress(id, 0)
        SyncLog.write("file \(id.uuidString.prefix(4)): uploading")
        let files = files
        let result: Result<CKRecord, Error> = await withCheckedContinuation { continuation in
            let operation = CKModifyRecordsOperation(recordsToSave: [record])
            // A new record: if it exists already (an earlier upload went through), iCloud says so.
            operation.savePolicy = .ifServerRecordUnchanged
            operation.qualityOfService = .userInitiated
            operation.perRecordProgressBlock = { _, progress in
                Task { @MainActor in if files.uploads[id] != nil { files.setUploadProgress(id, progress) } }
            }
            var saved: Result<CKRecord, Error>?
            operation.perRecordSaveBlock = { _, result in saved = result }
            operation.modifyRecordsResultBlock = { result in
                if case let .failure(error) = result, saved == nil { saved = .failure(error) }
                continuation.resume(returning: saved ?? .failure(CKError(.internalError)))
            }
            database.add(operation)
        }
        files.setUploadProgress(id, nil)

        switch result {
        case let .success(saved):
            uploaded(id, record: saved)
        case let .failure(error):
            let ckError = error as? CKError
            if ckError?.code == .serverRecordChanged, let server = ckError?.serverRecord {
                uploaded(id, record: server)
            } else if let message = Self.permanentFailure(error) {
                files.setFailure(id, message)
                SyncLog.write("file \(id.uuidString.prefix(4)): upload failed: \(error.localizedDescription)")
            } else {
                SyncLog.write("file \(id.uuidString.prefix(4)): upload failed for now: \(error.localizedDescription)")
            }
        }
    }

    private func uploaded(_ id: UUID, record: CKRecord) {
        if files.file(withID: id) == nil {
            // Deleted here while it was uploading: delete it in iCloud too.
            files.onDelete?(id)
            return
        }
        files.cloudSaved(id, systemFields: TabSync.systemFields(of: record))
        SyncLog.write("file \(id.uuidString.prefix(4)): uploaded")
    }

    // MARK: - Download

    private func download(_ file: StashedFile) async {
        let id = file.id
        files.setDownloadProgress(id, 0)
        SyncLog.write("file \(id.uuidString.prefix(4)): downloading")
        let files = files
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            let operation = CKFetchRecordsOperation(recordIDs: [TabSync.recordID(id)])
            operation.desiredKeys = ["asset"]
            operation.qualityOfService = .userInitiated
            operation.perRecordProgressBlock = { _, progress in
                Task { @MainActor in if files.downloads[id] != nil { files.setDownloadProgress(id, progress) } }
            }
            var fetched: Result<Void, Error>?
            operation.perRecordResultBlock = { _, result in
                switch result {
                case let .success(record):
                    // The asset's file only lasts as long as the operation: copy it right away.
                    if let url = (record["asset"] as? CKAsset)?.fileURL {
                        fetched = Result { try FileManager.default.copyItem(at: url, to: temporary) }
                    } else {
                        fetched = .failure(CKError(.assetFileNotFound))
                    }
                case let .failure(error):
                    fetched = .failure(error)
                }
            }
            operation.fetchRecordsResultBlock = { result in
                if case let .failure(error) = result, fetched == nil { fetched = .failure(error) }
                continuation.resume(returning: fetched ?? .failure(CKError(.internalError)))
            }
            database.add(operation)
        }
        files.setDownloadProgress(id, nil)
        defer { try? FileManager.default.removeItem(at: temporary) }

        switch result {
        case .success:
            do {
                try files.cloudDownloaded(id, from: temporary)
                SyncLog.write("file \(id.uuidString.prefix(4)): downloaded")
            } catch {
                files.setFailure(id, error.localizedDescription)
            }
        case let .failure(error):
            if (error as? CKError)?.code == .unknownItem {
                files.cloudDeleted(id) // deleted on another device in the meantime
            } else if let message = Self.permanentFailure(error) {
                files.setFailure(id, message)
                SyncLog.write("file \(id.uuidString.prefix(4)): download failed: \(error.localizedDescription)")
            } else {
                SyncLog.write("file \(id.uuidString.prefix(4)): download failed for now: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Errors

    /// `nil` for failures that may go away by themselves (offline, iCloud busy): those are tried again.
    private static func permanentFailure(_ error: Error) -> String? {
        guard let error = error as? CKError else { return error.localizedDescription }
        switch error.code {
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy,
             .notAuthenticated, .zoneNotFound, .accountTemporarilyUnavailable:
            return nil
        case .quotaExceeded:
            return String(localized: "Your iCloud storage is full.")
        case .limitExceeded:
            return String(localized: "Too large for iCloud.")
        default:
            return error.localizedDescription
        }
    }
}
