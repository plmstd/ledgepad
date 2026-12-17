import Foundation
import Testing

@MainActor
@Suite("File store")
struct FileStoreTests {
    let directory: URL
    let clock = TestClock()
    let store: FileStore

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FileStoreTests-\(UUID().uuidString)")
        let clock = clock
        store = FileStore(directory: directory, now: { clock.now })
    }

    private func sampleFile(_ name: String = "notes.txt", text: String = "hello") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try Data(text.utf8).write(to: url)
        return url
    }

    private func cloudFile(size: Int64, name: String = "remote.mov") -> StashedFile {
        StashedFile(
            id: UUID(), name: name, typeIdentifier: "com.apple.quicktime-movie", size: size,
            createdAt: clock.now, systemFields: Data([1]), hasThumbnail: false
        )
    }

    @Test func addingCopiesTheFileAndWaitsForUpload() async throws {
        var added = 0
        store.onAdd = { added += 1 }
        let source = try sampleFile()
        let file = try await store.add(contentsOf: source, name: "notes.txt")

        #expect(store.files.map(\.id) == [file.id])
        #expect(file.size == 5)
        #expect(FileManager.default.fileExists(atPath: source.path)) // copied, not moved
        #expect(try String(contentsOf: #require(store.localURL(of: file.id)), encoding: .utf8) == "hello")
        #expect(store.status(of: file.id) == .waitingToUpload)
        #expect(store.filesToUpload().map(\.id) == [file.id])
        #expect(added == 1)
    }

    @Test func newestFirstAndKeptAcrossLaunches() async throws {
        let first = try await store.add(contentsOf: try sampleFile("a.txt"))
        clock.advance(by: 10)
        let second = try await store.add(contentsOf: try sampleFile("b.txt"))
        #expect(store.files.map(\.id) == [second.id, first.id])

        let reopened = FileStore(directory: directory)
        #expect(reopened.files.map(\.id) == [second.id, first.id])
        #expect(reopened.localURL(of: first.id) != nil)
    }

    @Test func uploadedFileIsReady() async throws {
        let file = try await store.add(contentsOf: try sampleFile())
        store.cloudSaved(file.id, systemFields: Data([7]))
        #expect(store.status(of: file.id) == .ready)
        #expect(store.filesToUpload().isEmpty)
    }

    @Test func deletingRemovesTheFolderAndTellsICloud() async throws {
        var deleted: [UUID] = []
        store.onDelete = { deleted.append($0) }
        let file = try await store.add(contentsOf: try sampleFile())
        let url = try #require(store.localURL(of: file.id))

        store.delete(file.id)
        #expect(store.files.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(deleted == [file.id])
    }

    @Test func fileFromAnotherDeviceIsListedAndLoadsWhenSmall() throws {
        let small = cloudFile(size: 1_000)
        let large = cloudFile(size: FileStore.automaticDownloadLimit + 1)
        store.cloudChanged(small, thumbnail: nil)
        store.cloudChanged(large, thumbnail: nil)

        #expect(store.files.count == 2)
        #expect(store.status(of: small.id) == .inCloud)
        #expect(store.filesToDownloadAutomatically().map(\.id) == [small.id])
        #expect(store.filesToUpload().isEmpty)
    }

    @Test func downloadedFileIsReady() throws {
        let remote = cloudFile(size: 5, name: "clip.mov")
        store.cloudChanged(remote, thumbnail: try sampleFile("thumb.jpg"))
        #expect(store.file(withID: remote.id)?.hasThumbnail == true)

        try store.cloudDownloaded(remote.id, from: try sampleFile())
        #expect(store.status(of: remote.id) == .ready)
        #expect(store.localURL(of: remote.id)?.lastPathComponent == "clip.mov")
        #expect(store.filesToDownloadAutomatically().isEmpty)
    }

    @Test func deletedOnAnotherDevice() async throws {
        let file = try await store.add(contentsOf: try sampleFile())
        store.cloudSaved(file.id, systemFields: Data([7]))
        store.cloudDeleted(file.id)
        #expect(store.files.isEmpty)
    }

    @Test func failedTransferIsShownAndNotRetriedByItself() async throws {
        let file = try await store.add(contentsOf: try sampleFile())
        store.setFailure(file.id, "Too large for iCloud.")
        #expect(store.status(of: file.id) == .failed("Too large for iCloud."))
        #expect(store.filesToUpload().isEmpty)

        var retried = 0
        store.onAdd = { retried += 1 }
        store.retry(file.id)
        #expect(store.status(of: file.id) == .waitingToUpload)
        #expect(retried == 1)
    }

    @Test func otherICloudAccount() async throws {
        let local = try await store.add(contentsOf: try sampleFile())
        store.cloudSaved(local.id, systemFields: Data([7]))
        let remoteOnly = cloudFile(size: 10)
        store.cloudChanged(remoteOnly, thumbnail: nil)

        store.forgetCloudState()
        #expect(store.files.map(\.id) == [local.id]) // only in the old account's iCloud: gone
        #expect(store.status(of: local.id) == .waitingToUpload) // uploaded again
    }

    @Test func namesFromOutsideStayInTheirFolder() {
        #expect(FileStore.safeName("../../etc/passwd") == "..-..-etc-passwd")
        #expect(FileStore.safeName("  ") == "File")
        #expect(FileStore.safeName("thumbnail.jpg") == "File")
        #expect(FileStore.safeName("IMG_0001.HEIC") == "IMG_0001.HEIC")
    }

    // MARK: - Import (drops, clipboard)

    @Test func droppedFileURLIsCopiedAndKept() async throws {
        let source = try sampleFile("dropped.txt")
        let provider = try #require(NSItemProvider(contentsOf: source))
        let item = try #require(await FileImport.load(from: provider))
        #expect(!item.isTemporary)
        try await FileImport.add(item, to: store)

        #expect(store.files.count == 1)
        #expect(FileManager.default.fileExists(atPath: source.path)) // the original stays where it was
    }

    @Test func pastedDataBecomesAFileAndTheTemporaryCopyIsRemoved() async throws {
        let provider = NSItemProvider(item: Data("pasted text".utf8) as NSData, typeIdentifier: "public.utf8-plain-text")
        provider.suggestedName = "Snippet"
        let item = try #require(await FileImport.load(from: provider))
        #expect(item.isTemporary)
        #expect(item.url.lastPathComponent == "Snippet.txt")
        try await FileImport.add(item, to: store)

        let file = try #require(store.files.first)
        #expect(file.name == "Snippet.txt")
        #expect(try String(contentsOf: #require(store.localURL(of: file.id)), encoding: .utf8) == "pasted text")
        #expect(!FileManager.default.fileExists(atPath: item.url.deletingLastPathComponent().path))
    }

    @Test func foldersAreRefused() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await #expect(throws: FileImport.Failure.self) {
            try await FileImport.add(FileImport.Item(url: folder, isTemporary: false), to: store)
        }
        #expect(store.files.isEmpty)
    }

    @Test func namesOfDroppedItems() {
        let date = Date(timeIntervalSince1970: 0)
        // The source's own name wins, with the type's extension if it has none.
        #expect(FileImport.name(suggested: "Screenshot", file: nil, type: .png, date: date) == "Screenshot.png")
        #expect(FileImport.name(suggested: "IMG_0001.HEIC", file: nil, type: .heic, date: date) == "IMG_0001.HEIC")
        // Otherwise the name of the file handed over (Photos), unless it is a temporary one.
        #expect(FileImport.name(suggested: nil, file: URL(fileURLWithPath: "/tmp/x/IMG_1234.jpeg"), type: .jpeg, date: date) == "IMG_1234.jpeg")
        let temporary = URL(fileURLWithPath: "/tmp/x/\(UUID().uuidString).jpeg")
        let fallback = FileImport.name(suggested: nil, file: temporary, type: .jpeg, date: date)
        #expect(fallback.hasPrefix("Image 1970-01-01 "))
        #expect(fallback.hasSuffix(".jpeg"))
        #expect(!fallback.contains("Pasted"))
    }

    // MARK: - Moving out

    @Test func movedOutFileLeavesTheListButStaysOnDiskForAWhile() async throws {
        var deleted: [UUID] = []
        store.onDelete = { deleted.append($0) }
        let file = try await store.add(contentsOf: try sampleFile())
        let url = try #require(store.localURL(of: file.id))

        store.delete(file.id, keepingLocalCopyFor: .milliseconds(200))
        #expect(store.files.isEmpty)
        #expect(deleted == [file.id]) // gone from iCloud too
        #expect(FileManager.default.fileExists(atPath: url.path)) // the other side may still be copying it

        try await Task.sleep(for: .milliseconds(500))
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    @Test func leftoverFoldersAreRemovedAtLaunch() async throws {
        let kept = try await store.add(contentsOf: try sampleFile("kept.txt"))
        let movedOut = try await store.add(contentsOf: try sampleFile("moved.txt"))
        let movedOutURL = try #require(store.localURL(of: movedOut.id))
        store.delete(movedOut.id, keepingLocalCopyFor: .seconds(600)) // the app quits before that

        let relaunched = FileStore(directory: directory)
        #expect(relaunched.files.map(\.id) == [kept.id])
        #expect(relaunched.localURL(of: kept.id) != nil)
        #expect(!FileManager.default.fileExists(atPath: movedOutURL.deletingLastPathComponent().path))
    }

    @Test func sharedFilesAreTakenOverWithTheirUploadState() async throws {
        let inboxDirectory = directory.deletingLastPathComponent().appendingPathComponent("Inbox-\(UUID().uuidString)")
        let inbox = FileStore(directory: inboxDirectory)
        let uploaded = try await inbox.add(contentsOf: try sampleFile("photo.jpg"))
        inbox.cloudSaved(uploaded.id, systemFields: Data([3]))
        clock.advance(by: 5)
        let waiting = try await inbox.add(contentsOf: try sampleFile("report.pdf", text: "pdf"))
        var added = 0
        store.onAdd = { added += 1 }

        #expect(store.adoptFiles(fromInbox: inboxDirectory) == 2)

        #expect(Set(store.files.map(\.id)) == [uploaded.id, waiting.id])
        #expect(store.status(of: uploaded.id) == .ready) // not uploaded again
        #expect(store.status(of: waiting.id) == .waitingToUpload)
        #expect(try String(contentsOf: #require(store.localURL(of: waiting.id)), encoding: .utf8) == "pdf")
        #expect(added == 1)
        // The inbox is empty again, and taking over twice adds nothing.
        #expect(FileStore(directory: inboxDirectory).files.isEmpty)
        #expect(store.adoptFiles(fromInbox: inboxDirectory) == 0)
        #expect(FileStore(directory: directory).files.count == 2)
    }

    @Test func sharedFileAlreadyListedFromICloudGetsItsContents() async throws {
        let inboxDirectory = directory.deletingLastPathComponent().appendingPathComponent("Inbox-\(UUID().uuidString)")
        let inbox = FileStore(directory: inboxDirectory)
        let shared = try await inbox.add(contentsOf: try sampleFile("clip.txt", text: "clip"))
        inbox.cloudSaved(shared.id, systemFields: Data([4]))
        // iCloud was quicker: the file is listed, but only in iCloud.
        store.cloudChanged(try #require(inbox.file(withID: shared.id)), thumbnail: nil)
        #expect(store.status(of: shared.id) == .inCloud)

        #expect(store.adoptFiles(fromInbox: inboxDirectory) == 1)

        #expect(store.files.count == 1)
        #expect(store.status(of: shared.id) == .ready)
        #expect(try String(contentsOf: #require(store.localURL(of: shared.id)), encoding: .utf8) == "clip")
    }

    @Test func photosGetTheUsualJPGExtension() {
        #expect(FileImport.photoName("IMG_0007.jpeg") == "IMG_0007.jpg")
        #expect(FileImport.photoName("IMG_0007.JPEG") == "IMG_0007.jpg")
        #expect(FileImport.photoName("IMG_0008.heic") == "IMG_0008.heic")
        #expect(FileImport.photoName("Notes") == "Notes")
    }

    @Test func ownDragsAreRecognized() {
        let own = NSItemProvider()
        own.registerDataRepresentation(forTypeIdentifier: FileImport.ownTypeIdentifier, visibility: .all) { completion in
            completion(Data(), nil)
            return nil
        }
        #expect(FileImport.isOwn(own))
        #expect(!FileImport.isOwn(NSItemProvider(item: Data() as NSData, typeIdentifier: "public.png")))
    }
}
