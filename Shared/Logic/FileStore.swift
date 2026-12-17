import Foundation
import Observation
import UniformTypeIdentifiers

/// The files of the "Files" section on this device: a list (`index.json`) plus one folder per file
/// with the file itself and a small thumbnail.
///
/// A file can be here, in iCloud, or both. Files added here are uploaded; files from other devices
/// are listed right away (with their thumbnail) and their contents load when needed (`FileTransfers`).
/// Files are only deleted by hand.
@MainActor
@Observable
final class FileStore {
    /// Newest first.
    private(set) var files: [StashedFile] = []
    /// Running uploads and downloads: progress from 0 to 1.
    private(set) var uploads: [UUID: Double] = [:]
    private(set) var downloads: [UUID: Double] = [:]
    /// Last failed transfer per file (cleared by the next attempt).
    private(set) var failures: [UUID: String] = [:]

    /// A file was added here (upload it).
    @ObservationIgnored var onAdd: (() -> Void)?
    /// A file was deleted here (delete it in iCloud).
    @ObservationIgnored var onDelete: ((UUID) -> Void)?
    /// A download was asked for (tapped).
    @ObservationIgnored var onDownloadRequest: ((UUID) -> Void)?

    @ObservationIgnored let directory: URL
    @ObservationIgnored private let now: () -> Date

    /// Files up to this size load on every device by themselves; larger ones when tapped.
    nonisolated static let automaticDownloadLimit: Int64 = 50 * 1024 * 1024
    nonisolated static let thumbnailName = "thumbnail.jpg"

    init(directory: URL, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.now = now
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // A file whose folder is gone (cleaned up by hand) is only listed if iCloud still has it.
        let stored = Self.readIndex(at: directory.appendingPathComponent("index.json"))
        files = stored.filter { file in
            file.isInCloud || FileManager.default.fileExists(atPath: directory
                .appendingPathComponent(file.id.uuidString).appendingPathComponent(file.name).path)
        }
        // Only with an index that could be read: never clear out the folders because of a broken one.
        if let data = try? Data(contentsOf: directory.appendingPathComponent("index.json")),
           (try? JSONDecoder().decode([StashedFile].self, from: data)) != nil {
            Self.removeFolders(in: directory, except: Set(files.map(\.id)))
        }
    }

    /// Folders of files no longer listed: left behind by `delete(_:keepingLocalCopyFor:)` when the
    /// app quit before the time was up.
    private static func removeFolders(in directory: URL, except listed: Set<UUID>) {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for entry in entries {
            guard let id = UUID(uuidString: entry.lastPathComponent), !listed.contains(id) else { continue }
            try? manager.removeItem(at: entry)
        }
    }

    /// `Application Support/Ledgepad/Files` (inside the sandbox container on macOS).
    static func defaultDirectory() throws -> URL {
        try Persistence.storeURL().deletingLastPathComponent().appendingPathComponent("Files", isDirectory: true)
    }

    // MARK: - Reading

    func file(withID id: UUID) -> StashedFile? {
        files.first { $0.id == id }
    }

    /// The file on this device, `nil` while it is only in iCloud.
    func localURL(of id: UUID) -> URL? {
        guard let file = file(withID: id) else { return nil }
        let url = folder(of: id).appendingPathComponent(file.name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func thumbnailURL(of id: UUID) -> URL? {
        let url = folder(of: id).appendingPathComponent(Self.thumbnailName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func status(of id: UUID) -> FileStatus {
        if let progress = uploads[id] { return .uploading(progress) }
        if let progress = downloads[id] { return .downloading(progress) }
        if let failure = failures[id] { return .failed(failure) }
        guard let file = file(withID: id) else { return .ready }
        let isLocal = localURL(of: id) != nil
        if !file.isInCloud { return isLocal ? .waitingToUpload : .failed(String(localized: "Missing on this device")) }
        return isLocal ? .ready : .inCloud
    }

    /// Files to upload: here, but not in iCloud yet (oldest first).
    func filesToUpload() -> [StashedFile] {
        files.reversed().filter { !$0.isInCloud && failures[$0.id] == nil && localURL(of: $0.id) != nil }
    }

    /// Files to download by themselves: in iCloud, not here, small enough (oldest first).
    func filesToDownloadAutomatically() -> [StashedFile] {
        files.reversed().filter {
            $0.isInCloud && $0.size <= Self.automaticDownloadLimit && failures[$0.id] == nil && localURL(of: $0.id) == nil
        }
    }

    // MARK: - Adding and deleting

    /// Copies (or, for temporary files, moves) a file into the store and makes its thumbnail.
    @discardableResult
    func add(contentsOf source: URL, name: String? = nil, moving: Bool = false) async throws -> StashedFile {
        let id = UUID()
        let folder = folder(of: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileName = Self.safeName(name ?? source.lastPathComponent)
        let destination = folder.appendingPathComponent(fileName)
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        do {
            if moving {
                try FileManager.default.moveItem(at: source, to: destination)
            } else {
                try FileManager.default.copyItem(at: source, to: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        let values = try? destination.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        let type = values?.contentType ?? UTType(filenameExtension: destination.pathExtension) ?? .data
        let thumbnail = await Thumbnail.jpeg(for: destination)
        if let thumbnail {
            try? thumbnail.write(to: folder.appendingPathComponent(Self.thumbnailName))
        }
        let file = StashedFile(
            id: id, name: fileName, typeIdentifier: type.identifier, size: Int64(values?.fileSize ?? 0),
            createdAt: now(), systemFields: nil, hasThumbnail: thumbnail != nil
        )
        insert(file)
        SyncLog.write("file \(id.uuidString.prefix(4)) added (\(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)))")
        onAdd?()
        return file
    }

    /// Takes over the files the share extension put into its inbox (iPhone, "Share > Ledgepad"),
    /// together with what it knows: a file it uploaded already is not uploaded again. A file that is
    /// listed here already (iCloud was quicker) gets its contents. Returns how many were taken over.
    @discardableResult
    func adoptFiles(fromInbox inbox: URL) -> Int {
        let manager = FileManager.default
        let indexURL = inbox.appendingPathComponent("index.json")
        var adopted = 0
        for shared in Self.readIndex(at: indexURL) {
            let source = inbox.appendingPathComponent(shared.id.uuidString, isDirectory: true)
            guard manager.fileExists(atPath: source.appendingPathComponent(shared.name).path) else { continue }
            let destination = folder(of: shared.id)
            if let index = files.firstIndex(where: { $0.id == shared.id }) {
                try? manager.createDirectory(at: destination, withIntermediateDirectories: true)
                let name = files[index].name
                if !manager.fileExists(atPath: destination.appendingPathComponent(name).path) {
                    try? manager.moveItem(at: source.appendingPathComponent(shared.name), to: destination.appendingPathComponent(name))
                }
                if !files[index].hasThumbnail, shared.hasThumbnail,
                   (try? manager.moveItem(at: source.appendingPathComponent(Self.thumbnailName),
                                          to: destination.appendingPathComponent(Self.thumbnailName))) != nil {
                    files[index].hasThumbnail = true
                }
                if files[index].systemFields == nil { files[index].systemFields = shared.systemFields }
                try? manager.removeItem(at: source)
            } else {
                try? manager.removeItem(at: destination)
                guard (try? manager.moveItem(at: source, to: destination)) != nil else { continue }
                files.append(shared)
            }
            adopted += 1
        }
        try? manager.removeItem(at: indexURL)
        Self.removeAbandonedFolders(in: inbox)
        guard adopted > 0 else { return 0 }
        files.sort { $0.createdAt > $1.createdAt }
        writeIndex()
        SyncLog.write("\(adopted) shared file(s) taken over")
        onAdd?()
        return adopted
    }

    /// Folders the share extension started but never listed (it was stopped while copying).
    private static func removeAbandonedFolders(in inbox: URL) {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for entry in entries where UUID(uuidString: entry.lastPathComponent) != nil {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified < Date().addingTimeInterval(-3600) { try? manager.removeItem(at: entry) }
        }
    }

    func delete(_ id: UUID) {
        guard files.contains(where: { $0.id == id }) else { return }
        remove(id)
        // Also when it was not in iCloud yet: an upload that is still running may save it anyway.
        onDelete?(id)
    }

    /// Moved out (dragged to the Finder or another app): gone from the list and from iCloud right
    /// away, but the file itself stays on disk a while longer, as the other side may still be
    /// copying it.
    func delete(_ id: UUID, keepingLocalCopyFor delay: Duration) {
        guard files.contains(where: { $0.id == id }) else { return }
        remove(id, keepingFolder: true)
        onDelete?(id)
        let folder = folder(of: id)
        Task {
            try? await Task.sleep(for: delay)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Tapped while only in iCloud.
    func requestDownload(of id: UUID) {
        failures[id] = nil
        onDownloadRequest?(id)
    }

    /// Tried again after a failure (tapped).
    func retry(_ id: UUID) {
        failures[id] = nil
        if file(withID: id)?.isInCloud == true { onDownloadRequest?(id) } else { onAdd?() }
    }

    // MARK: - iCloud (called by `FileTransfers` and `TabSync`)

    /// A file record from iCloud: new files are listed (with their thumbnail), known ones remember the
    /// record's version.
    func cloudChanged(_ cloud: StashedFile, thumbnail: URL?) {
        if let index = files.firstIndex(where: { $0.id == cloud.id }) {
            files[index].systemFields = cloud.systemFields
            if !files[index].hasThumbnail, let thumbnail, copyThumbnail(thumbnail, for: cloud.id) {
                files[index].hasThumbnail = true
            }
            writeIndex()
            return
        }
        try? FileManager.default.createDirectory(at: folder(of: cloud.id), withIntermediateDirectories: true)
        var file = cloud
        file.hasThumbnail = thumbnail.map { copyThumbnail($0, for: cloud.id) } ?? false
        insert(file)
    }

    func cloudSaved(_ id: UUID, systemFields: Data) {
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        files[index].systemFields = systemFields
        writeIndex()
    }

    func cloudDeleted(_ id: UUID) {
        remove(id)
    }

    /// The contents of a file downloaded from iCloud.
    func cloudDownloaded(_ id: UUID, from asset: URL) throws {
        guard let file = file(withID: id) else { return }
        let destination = folder(of: id).appendingPathComponent(file.name)
        try FileManager.default.createDirectory(at: folder(of: id), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: asset, to: destination)
        touch()
    }

    /// Another iCloud account: files only in the old account's iCloud go away, the others are uploaded again.
    func forgetCloudState() {
        for file in files where localURL(of: file.id) == nil { remove(file.id) }
        for index in files.indices { files[index].systemFields = nil }
        writeIndex()
    }

    func setUploadProgress(_ id: UUID, _ progress: Double?) { uploads[id] = progress }
    func setDownloadProgress(_ id: UUID, _ progress: Double?) { downloads[id] = progress }
    func setFailure(_ id: UUID, _ message: String?) { failures[id] = message }

    // MARK: - Storage

    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    private func folder(of id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func insert(_ file: StashedFile) {
        files.append(file)
        files.sort { $0.createdAt > $1.createdAt }
        writeIndex()
    }

    private func remove(_ id: UUID, keepingFolder: Bool = false) {
        files.removeAll { $0.id == id }
        uploads[id] = nil
        downloads[id] = nil
        failures[id] = nil
        if !keepingFolder { try? FileManager.default.removeItem(at: folder(of: id)) }
        writeIndex()
    }

    /// Redraws views that show whether a file is on this device.
    private func touch() {
        files = files
    }

    private func copyThumbnail(_ source: URL, for id: UUID) -> Bool {
        let destination = folder(of: id).appendingPathComponent(Self.thumbnailName)
        try? FileManager.default.removeItem(at: destination)
        return (try? FileManager.default.copyItem(at: source, to: destination)) != nil
    }

    private func writeIndex() {
        guard let data = try? JSONEncoder().encode(files) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private static func readIndex(at url: URL) -> [StashedFile] {
        guard let data = try? Data(contentsOf: url),
              let files = try? JSONDecoder().decode([StashedFile].self, from: data) else { return [] }
        return files.sorted { $0.createdAt > $1.createdAt }
    }

    /// A file name without path separators (names come from other apps and devices).
    nonisolated static func safeName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." || cleaned == Self.thumbnailName ? "File" : cleaned
    }
}
