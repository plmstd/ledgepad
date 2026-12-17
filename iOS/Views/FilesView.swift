import Photos
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// The Files section: photos, videos and other files, newest first. Swipe left to delete, tap to
/// open (or to load from iCloud), swipe right or touch and hold to save a photo or video to Photos.
struct FilesView: View {
    let environment: AppEnvironment

    @State private var isPhotoPickerPresented = false
    @State private var isFileImporterPresented = false
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var previewURL: URL?
    /// Items being copied in right now (picker, file importer, paste).
    @State private var importing = 0
    @State private var toast: Toast?

    var body: some View {
        let files = environment.files
        let syncs = environment.sync?.uploadsFiles ?? false

        NavigationStack {
            List {
                if importing > 0 {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Adding \(importing) item(s)…")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(files.files) { file in
                    FileRow(file: file, files: files, showsUploads: syncs)
                        // The divider runs under the thumbnail too, not only under the name.
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        .contentShape(Rectangle())
                        .onTapGesture { open(file) }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                withAnimation { files.delete(file.id) }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            if canSaveToPhotos(file) {
                                Button { saveToPhotos(file) } label: {
                                    Label("Save to Photos", systemImage: "square.and.arrow.down")
                                }
                                .tint(.blue)
                            }
                        }
                        .contextMenu { menu(for: file) }
                }
            }
            .listStyle(.plain)
            .overlay {
                if files.files.isEmpty && importing == 0 {
                    ContentUnavailableView {
                        Label("No Files", systemImage: "photo.on.rectangle.angled")
                    } description: {
                        Text("Photos, videos and files you add here are kept on all your devices until you delete them.")
                    } actions: {
                        addMenu
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .refreshable {
                environment.sync?.syncNow()
                try? await Task.sleep(for: .milliseconds(600))
            }
            .navigationTitle("Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    addMenu
                }
            }
        }
        .photosPicker(
            isPresented: $isPhotoPickerPresented, selection: $pickedPhotos,
            matching: .any(of: [.images, .videos]), preferredItemEncoding: .current
        )
        .onChange(of: pickedPhotos) { _, items in
            guard !items.isEmpty else { return }
            pickedPhotos = []
            importPhotos(items)
        }
        .fileImporter(isPresented: $isFileImporterPresented, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { importFiles(urls) }
        }
        .quickLookPreview($previewURL)
        .overlay(alignment: .bottom) {
            ToastView(toast: $toast)
        }
    }

    // MARK: - Adding

    private var addMenu: some View {
        Menu {
            Button("Photos & Videos", systemImage: "photo.on.rectangle") { isPhotoPickerPresented = true }
            Button("Files", systemImage: "folder") { isFileImporterPresented = true }
            Button("Paste", systemImage: "doc.on.clipboard") { pasteFromClipboard() }
        } label: {
            Label("Add", systemImage: "plus")
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) {
        importing += items.count
        Task {
            var failed = 0
            for item in items {
                do {
                    if let picked = try await item.loadTransferable(type: PickedFile.self) {
                        try await environment.files.add(contentsOf: picked.url, moving: true)
                        try? FileManager.default.removeItem(at: picked.url.deletingLastPathComponent())
                    } else {
                        failed += 1
                    }
                } catch {
                    failed += 1
                }
                importing -= 1
            }
            if failed > 0 { toast = Toast(text: String(localized: "\(failed) item(s) could not be added"), isError: true) }
        }
    }

    private func importFiles(_ urls: [URL]) {
        importing += urls.count
        Task {
            var failed = 0
            for url in urls {
                do {
                    try await environment.files.add(contentsOf: url)
                } catch {
                    failed += 1
                }
                importing -= 1
            }
            if failed > 0 { toast = Toast(text: String(localized: "\(failed) item(s) could not be added"), isError: true) }
        }
    }

    private func pasteFromClipboard() {
        let providers = UIPasteboard.general.itemProviders
        guard !providers.isEmpty else {
            toast = Toast(text: String(localized: "The clipboard is empty"), isError: true)
            return
        }
        importing += providers.count
        Task {
            var failed = 0
            for provider in providers {
                do {
                    guard let item = await FileImport.load(from: provider) else { throw CocoaError(.fileReadUnknown) }
                    try await FileImport.add(item, to: environment.files)
                } catch {
                    failed += 1
                }
                importing -= 1
            }
            if failed > 0 { toast = Toast(text: String(localized: "\(failed) item(s) could not be added"), isError: true) }
        }
    }

    // MARK: - Opening, saving, deleting

    private func open(_ file: StashedFile) {
        let files = environment.files
        switch files.status(of: file.id) {
        case .inCloud:
            files.requestDownload(of: file.id)
        case .failed:
            files.retry(file.id)
        case .downloading:
            break
        default:
            previewURL = files.localURL(of: file.id)
        }
    }

    @ViewBuilder
    private func menu(for file: StashedFile) -> some View {
        if let url = environment.files.localURL(of: file.id) {
            ShareLink(item: url)
            if canSaveToPhotos(file) {
                Button("Save to Photos", systemImage: "square.and.arrow.down") { saveToPhotos(file) }
            }
        } else if file.isInCloud {
            Button("Download", systemImage: "icloud.and.arrow.down") { environment.files.requestDownload(of: file.id) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) {
            withAnimation { environment.files.delete(file.id) }
        }
    }

    private func canSaveToPhotos(_ file: StashedFile) -> Bool {
        (file.isImage || file.isMovie) && environment.files.localURL(of: file.id) != nil
    }

    private func saveToPhotos(_ file: StashedFile) {
        guard let url = environment.files.localURL(of: file.id) else { return }
        Task {
            do {
                try await PhotoLibrary.save(url, isVideo: file.isMovie)
                toast = Toast(text: String(localized: "Saved to Photos"), isError: false)
            } catch {
                toast = Toast(text: error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - Row

private struct FileRow: View {
    let file: StashedFile
    let files: FileStore
    /// Without iCloud, files are never uploaded: no "waiting to upload" then.
    let showsUploads: Bool

    var body: some View {
        HStack(spacing: 12) {
            FileThumbnail(file: file, url: files.thumbnailURL(of: file.id), size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)) · \(file.createdAt, format: .relative(presentation: .named))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                StatusLine(status: files.status(of: file.id), showsUploads: showsUploads)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct StatusLine: View {
    let status: FileStatus
    let showsUploads: Bool

    var body: some View {
        switch status {
        case .ready:
            EmptyView()
        case .waitingToUpload:
            if showsUploads {
                Label("Waiting to upload", systemImage: "icloud.and.arrow.up")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case let .uploading(progress):
            progressLine(String(localized: "Uploading \(Int(progress * 100)) %"), progress)
        case .inCloud:
            Label("In iCloud – tap to download", systemImage: "icloud.and.arrow.down")
                .font(.caption)
                .foregroundStyle(.tint)
        case let .downloading(progress):
            progressLine(String(localized: "Downloading \(Int(progress * 100)) %"), progress)
        case let .failed(message):
            Label("\(message) Tap to try again.", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private func progressLine(_ text: String, _ progress: Double) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: progress)
                .frame(width: 80)
            Text(text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

struct FileThumbnail: View {
    let file: StashedFile
    let url: URL?
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
            if let url, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            if file.isMovie {
                Image(systemName: "play.fill")
                    .font(.caption)
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var symbol: String {
        if file.isImage { return "photo" }
        if file.isMovie { return "film" }
        if file.type.conforms(to: .pdf) { return "doc.richtext" }
        if file.type.conforms(to: .archive) { return "doc.zipper" }
        return "doc"
    }
}

// MARK: - Toast

struct Toast: Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

private struct ToastView: View {
    @Binding var toast: Toast?

    var body: some View {
        Group {
            if let toast {
                Label(toast.text, systemImage: toast.isError ? "exclamationmark.circle" : "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.primary, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: toast)
        .allowsHitTesting(false)
        .onChange(of: toast) { _, current in
            guard let current else { return }
            UIAccessibility.post(notification: .announcement, argument: current.text)
            Task {
                try? await Task.sleep(for: .seconds(2))
                if toast == current { toast = nil }
            }
        }
    }
}

// MARK: - Picking and saving

/// A file handed over by the photo picker, copied to a temporary folder of its own.
private struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0.file) }
        FileRepresentation(importedContentType: .image) { try copy($0.file) }
        FileRepresentation(importedContentType: .item) { try copy($0.file) }
    }

    private static func copy(_ source: URL) throws -> PickedFile {
        PickedFile(url: try FileImport.copyToTemporaryFolder(source, name: FileImport.photoName(source.lastPathComponent)))
    }
}

private enum PhotoLibrary {
    enum Failure: LocalizedError {
        case notAllowed
        var errorDescription: String? {
            String(localized: "Ledgepad may not add to your photo library. You can allow it in the Settings app.")
        }
    }

    static func save(_ url: URL, isVideo: Bool) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.notAllowed }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: isVideo ? .video : .photo, fileURL: url, options: nil)
        }
    }
}
