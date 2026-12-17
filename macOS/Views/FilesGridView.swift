import AppKit
import OSLog
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Puts dropped, pasted and chosen files into the file store, one after the other, and keeps
/// count for the "Adding …" note. Files works like a clipboard: a file dragged in from the Finder is
/// moved (with ⌥ it is copied); ⌘V copies, ⌥⌘V moves.
@MainActor
@Observable
final class FileImportQueue {
    private(set) var pending = 0
    /// Short note at the bottom of the grid (errors, "Copied").
    var note: FileNote?

    private let files: FileStore

    private enum Source {
        case url(URL)
        case provider(NSItemProvider)
    }

    private enum Outcome {
        case added, moved, originalKept, skipped
    }

    init(files: FileStore) {
        self.files = files
    }

    func add(urls: [URL], movingOriginals: Bool = false) {
        run(urls.map(Source.url), moving: movingOriginals)
    }

    func add(providers: [NSItemProvider], movingOriginals: Bool = false) {
        run(providers.map(Source.provider), moving: movingOriginals)
    }

    /// File URLs on a pasteboard (Finder items). Reading them from the pasteboard is what grants the
    /// sandboxed app access to them.
    static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// ⌥⌘V: the files on the clipboard are moved in (Finder: Edit › Move Item Here).
    func moveFromClipboard() {
        let urls = Self.fileURLs(on: .general)
        guard !urls.isEmpty else {
            note = FileNote(text: String(localized: "There are no files on the clipboard"), isError: true)
            return
        }
        add(urls: urls, movingOriginals: true)
    }

    private func run(_ sources: [Source], moving: Bool) {
        guard !sources.isEmpty else { return }
        pending += sources.count
        Task {
            var failed = 0
            var kept = 0
            for source in sources {
                do {
                    if try await add(source, moving: moving) == .originalKept { kept += 1 }
                } catch {
                    failed += 1
                }
                pending -= 1
            }
            if failed > 0 {
                note = FileNote(text: String(localized: "\(failed) item(s) could not be added"), isError: true)
            } else if kept > 0 {
                note = FileNote(text: String(localized: "\(kept) item(s) copied; the originals could not be moved"), isError: true)
            }
        }
    }

    private func add(_ source: Source, moving: Bool) async throws -> Outcome {
        switch source {
        case let .url(url):
            return try await addFile(url, moving: moving)
        case let .provider(provider):
            if FileImport.isOwn(provider) { return .skipped }
            if let url = await FileImport.fileURL(from: provider) {
                // Without access to the file itself (sandbox), its contents still come through below.
                if let outcome = try? await addFile(url, moving: moving) { return outcome }
            }
            guard let item = await FileImport.loadRepresentation(from: provider) else { throw CocoaError(.fileReadUnknown) }
            try await FileImport.add(item, to: files)
            return .added
        }
    }

    private func addFile(_ url: URL, moving: Bool) async throws -> Outcome {
        let outcome = try await addFileWithoutLogging(url, moving: moving)
        Self.log.info("file added: \(String(describing: outcome), privacy: .public), moving requested: \(moving, privacy: .public)")
        return outcome
    }

    private static let log = Logger(subsystem: "io.palmstudio.ledgepad", category: "Files")

    private func addFileWithoutLogging(_ url: URL, moving: Bool) async throws -> Outcome {
        // A file dragged from the grid onto the grid again.
        if url.standardizedFileURL.path.hasPrefix(files.directory.standardizedFileURL.path) { return .skipped }
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { throw FileImport.Failure.folder }
        guard moving else {
            try await files.add(contentsOf: url)
            return .added
        }
        do {
            try await files.add(contentsOf: url, moving: true)
            return .moved
        } catch {
            Self.log.info("moving in failed: \(error.localizedDescription, privacy: .public)")
        }
        // Not allowed to move it out of its folder: copy it, then let the Finder put the original
        // in the Trash.
        try await files.add(contentsOf: url)
        do {
            let trashed = try await NSWorkspace.shared.recycle([url])
            return trashed.isEmpty ? .originalKept : .moved
        } catch {
            Self.log.info("moving the original to the Trash failed: \(error.localizedDescription, privacy: .public)")
            return .originalKept
        }
    }
}

struct FileNote: Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

/// The Files section on the Mac: a grid, newest first, used like a clipboard. Drop files anywhere on
/// it (moved in), drag them out to the Finder or another app (moved out), double-click opens them
/// in their app, Space shows Quick Look, Delete removes them.
struct FilesGridView: View {
    let environment: AppEnvironment
    let background: Color

    @State private var selection: Set<UUID> = []
    @State private var previewURL: URL?
    @State private var isDropTargeted = false
    /// The mouse press on a file, from mouse down to mouse up.
    @State private var press: Press?

    private struct Press {
        let id: UUID
        /// A plain click on a file of a larger selection: reduced to that file at mouse up,
        /// unless the press becomes a drag of the whole selection.
        var narrowsSelection: Bool
        var isDragging = false
    }
    @FocusState private var isFocused: Bool

    private static let acceptedTypes: [UTType] = [.fileURL, .image, .movie, .pdf, .data]

    var body: some View {
        let files = environment.files
        let imports = environment.fileImports

        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 176), spacing: 12, alignment: .top)], spacing: 16) {
                ForEach(files.files) { file in
                    FileCell(
                        file: file,
                        thumbnail: files.thumbnailURL(of: file.id),
                        status: files.status(of: file.id),
                        showsUploads: environment.sync?.uploadsFiles ?? false,
                        isSelected: selection.contains(file.id)
                    )
                    .gesture(pressGesture(for: file))
                    .contextMenu { menu(for: file) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 64) // room for the Notes | Files switch
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Not into the title bar: that would cover the tab bar.
        .background(background, ignoresSafeAreaEdges: [])
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { selection = [] }
        .overlay {
            if files.files.isEmpty && imports.pending == 0 {
                ContentUnavailableView {
                    Label("No Files", systemImage: "photo.on.rectangle.angled")
                } description: {
                    Text("Drop photos, videos and files here. They stay on all your devices until you delete them.")
                } actions: {
                    Button("Add Files…", action: chooseFiles)
                }
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            NoteView(pending: imports.pending, note: Bindable(imports).note)
        }
        .onDrop(of: Self.acceptedTypes, isTargeted: $isDropTargeted) { providers in
            // Dragged out of the grid and back onto it: nothing to do (and nothing moved out).
            if providers.contains(where: FileImport.isOwn) { return false }
            // Like the Finder: dragging moves, ⌥ copies.
            let moving = !NSEvent.modifierFlags.contains(.option)
            // Finder files are read from the drag pasteboard itself: only that way does the sandbox
            // let Ledgepad at the original (to move it), not just at a copy of its contents.
            let urls = FileImportQueue.fileURLs(on: NSPasteboard(name: .drag))
            if !urls.isEmpty {
                imports.add(urls: urls, movingOriginals: moving)
            } else {
                imports.add(providers: providers, movingOriginals: moving)
            }
            return true
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onPasteCommand(of: Self.acceptedTypes) { providers in
            // ⌘V copies; files copied in the Finder are read from the clipboard itself (see the drop above).
            let urls = FileImportQueue.fileURLs(on: .general)
            if !urls.isEmpty {
                imports.add(urls: urls)
            } else {
                imports.add(providers: providers)
            }
        }
        .onCopyCommand {
            selectedFiles.compactMap { files.localURL(of: $0.id) }.compactMap { NSItemProvider(contentsOf: $0) }
        }
        .onDeleteCommand(perform: deleteSelection)
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            deleteSelection()
            return .handled
        }
        .onKeyPress(.space) {
            if previewURL != nil {
                previewURL = nil
            } else if let file = selectedFiles.first {
                open(file, inQuickLook: true)
            }
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            moveSelection(press.key)
            return .handled
        }
        .onChange(of: files.files) { _, current in
            selection.formIntersection(current.map(\.id))
        }
        .onChange(of: environment.ui.filesFocusRequest) { _, _ in isFocused = true }
        .onChange(of: environment.ui.isChoosingFiles) { _, choosing in
            if choosing { chooseFiles() }
        }
        .quickLookPreview($previewURL, in: files.files.compactMap { files.localURL(of: $0.id) })
    }

    private var selectedFiles: [StashedFile] {
        environment.files.files.filter { selection.contains($0.id) }
    }

    // MARK: - Selection

    /// One gesture for selecting, opening and dragging, so a click selects at mouse down, like in the
    /// Finder. (A separate double-tap gesture would hold back every single click until the double-click
    /// time has passed.)
    private func pressGesture(for file: StashedFile) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if press?.id != file.id {
                    let event = NSApp.currentEvent
                    if (event?.clickCount ?? 1) >= 2 {
                        press = Press(id: file.id, narrowsSelection: false)
                        open(file)
                        return
                    }
                    let plain = NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty
                    let narrows = plain && selection.contains(file.id) && selection.count > 1
                    press = Press(id: file.id, narrowsSelection: narrows)
                    if narrows { isFocused = true } else { click(file) }
                }
                guard var current = press, !current.isDragging,
                      hypot(value.translation.width, value.translation.height) >= 4 else { return }
                current.isDragging = true
                current.narrowsSelection = false
                press = current
                startDrag(file)
            }
            .onEnded { _ in
                if let press, press.narrowsSelection { selection = [press.id] }
                press = nil
            }
    }

    private func click(_ file: StashedFile) {
        isFocused = true
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.command) {
            if selection.contains(file.id) { selection.remove(file.id) } else { selection.insert(file.id) }
        } else if modifiers.contains(.shift), let anchor = selectedFiles.first,
                  let from = environment.files.files.firstIndex(where: { $0.id == anchor.id }),
                  let to = environment.files.files.firstIndex(where: { $0.id == file.id }) {
            selection = Set(environment.files.files[min(from, to)...max(from, to)].map(\.id))
        } else {
            selection = [file.id]
        }
    }

    /// Arrow keys: left and right step through the files; up and down too, a row being hard to know here.
    private func moveSelection(_ key: KeyEquivalent) {
        let all = environment.files.files
        guard !all.isEmpty else { return }
        let current = all.firstIndex { selection.contains($0.id) }
        let step = (key == .leftArrow || key == .upArrow) ? -1 : 1
        let next = current.map { min(max($0 + step, 0), all.count - 1) } ?? 0
        selection = [all[next].id]
        if previewURL != nil { previewURL = environment.files.localURL(of: all[next].id) }
    }

    // MARK: - Actions

    /// Opens the file in its app like the Finder does (or in Quick Look), or loads it from iCloud first,
    /// or tries a failed transfer again.
    private func open(_ file: StashedFile, inQuickLook: Bool = false) {
        let files = environment.files
        switch files.status(of: file.id) {
        case .inCloud:
            files.requestDownload(of: file.id)
        case .failed:
            files.retry(file.id)
        case .downloading:
            break
        default:
            guard let url = files.localURL(of: file.id) else { return }
            if inQuickLook {
                previewURL = url
            } else {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// Drags the file out (with the rest of the selection if it is part of it); see `FileDragOut`.
    private func startDrag(_ file: StashedFile) {
        let targets = selection.contains(file.id) ? selectedFiles : [file]
        environment.fileDragOut.begin(targets)
    }

    @ViewBuilder
    private func menu(for file: StashedFile) -> some View {
        let files = environment.files
        // A right click acts on the selection if the file is part of it, otherwise on the file alone.
        let targets = selection.contains(file.id) ? selectedFiles : [file]
        let urls = targets.compactMap { files.localURL(of: $0.id) }

        if let url = files.localURL(of: file.id) {
            Button("Quick Look") { previewURL = url }
            Button("Open") { NSWorkspace.shared.open(url) }
            Divider()
            Button("Copy") { copy(urls) }
            Button(targets.count > 1 ? "Export \(targets.count) Files…" : "Export…") { export(targets) }
            ShareLink(items: urls) { Label("Share…", systemImage: "square.and.arrow.up") }
        } else if case .failed = files.status(of: file.id) {
            Button("Try Again") { files.retry(file.id) }
        } else if file.isInCloud {
            Button("Download") { files.requestDownload(of: file.id) }
        }
        Divider()
        Button(targets.count > 1 ? "Delete \(targets.count) Files" : "Delete", role: .destructive) {
            delete(targets)
        }
    }

    private func copy(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
        environment.fileImports.note = FileNote(text: String(localized: "Copied"), isError: false)
    }

    private func deleteSelection() {
        delete(selectedFiles)
    }

    private func delete(_ targets: [StashedFile]) {
        withAnimation(.easeOut(duration: 0.2)) {
            for file in targets { environment.files.delete(file.id) }
        }
        selection.subtract(targets.map(\.id))
    }

    private func chooseFiles() {
        environment.ui.isChoosingFiles = false
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = String(localized: "Add")
        let imports = environment.fileImports
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            imports.add(urls: panel.urls)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }

    /// One file: a save panel. Several: a folder to put them in.
    private func export(_ targets: [StashedFile]) {
        let files = environment.files
        let sources = targets.compactMap { file in files.localURL(of: file.id).map { (file, $0) } }
        guard !sources.isEmpty else { return }
        let window = NSApp.keyWindow
        let imports = environment.fileImports
        let finish: (Bool) -> Void = { ok in
            imports.note = ok
                ? FileNote(text: String(localized: "Exported"), isError: false)
                : FileNote(text: String(localized: "Could not export"), isError: true)
        }
        if sources.count == 1, let (file, source) = sources.first {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = file.name
            let handler: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let destination = panel.url else { return }
                finish(Self.copyReplacing(source, to: destination))
            }
            if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = String(localized: "Export")
            let handler: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let folder = panel.url else { return }
                let ok = sources.allSatisfy { file, source in
                    Self.copyReplacing(source, to: folder.appendingPathComponent(file.name))
                }
                finish(ok)
            }
            if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
        }
    }

    private static func copyReplacing(_ source: URL, to destination: URL) -> Bool {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            guard (try? manager.removeItem(at: destination)) != nil else { return false }
        }
        return (try? manager.copyItem(at: source, to: destination)) != nil
    }
}

// MARK: - Cell

/// Decoded thumbnails, so redrawing the grid (on every change of the selection) does not read them
/// from disk again. A thumbnail never changes once written; a new file gets a new folder.
@MainActor
private enum ThumbnailCache {
    private static let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 500
        return cache
    }()

    static func image(at url: URL) -> NSImage? {
        if let image = cache.object(forKey: url as NSURL) { return image }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

private struct FileCell: View {
    let file: StashedFile
    let thumbnail: URL?
    let status: FileStatus
    let showsUploads: Bool
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 6) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { picture }
                .overlay(alignment: .topTrailing) { badge }
                .overlay(alignment: .bottom) { progress }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 3 : 1)
                }

            VStack(spacing: 2) {
                Text(file.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .background(isSelected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                detail
                    .font(.system(size: 10))
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .help(helpText)
    }

    @ViewBuilder
    private var picture: some View {
        ZStack {
            Color.primary.opacity(0.05)
            if let thumbnail, let image = ThumbnailCache.image(at: thumbnail) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                VStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.system(size: 30, weight: .light))
                    Text(file.type.preferredFilenameExtension?.uppercased() ?? "")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(.secondary)
            }
            if file.isMovie {
                Image(systemName: "play.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.white)
                    .shadow(radius: 3)
            }
        }
        .opacity(status == .inCloud ? 0.55 : 1)
    }

    @ViewBuilder
    private var badge: some View {
        switch status {
        case .inCloud:
            symbolBadge("icloud.and.arrow.down", color: .accentColor)
        case .waitingToUpload where showsUploads:
            symbolBadge("icloud.and.arrow.up", color: .secondary)
        case .failed:
            symbolBadge("exclamationmark.triangle.fill", color: .red)
        default:
            EmptyView()
        }
    }

    private func symbolBadge(_ name: String, color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(5)
            .background(.regularMaterial, in: Circle())
            .padding(6)
    }

    @ViewBuilder
    private var progress: some View {
        switch status {
        case let .uploading(value), let .downloading(value):
            ProgressView(value: value)
                .progressViewStyle(.linear)
                .controlSize(.small)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(.regularMaterial)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch status {
        case .waitingToUpload where showsUploads:
            Text("Waiting to upload").foregroundStyle(.secondary)
        case let .uploading(value):
            Text("Uploading \(Int(value * 100)) %").foregroundStyle(.secondary).monospacedDigit()
        case let .downloading(value):
            Text("Downloading \(Int(value * 100)) %").foregroundStyle(.secondary).monospacedDigit()
        case .inCloud:
            Text("In iCloud").foregroundStyle(.tint)
        case let .failed(message):
            Text(message).foregroundStyle(.red)
        default:
            Text("\(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)) · \(file.createdAt, format: .relative(presentation: .named))")
                .foregroundStyle(.secondary)
        }
    }

    private var helpText: String {
        switch status {
        case .inCloud: String(localized: "\(file.name) – double-click to download")
        case let .failed(message): String(localized: "\(message) Double-click to try again.")
        default: file.name
        }
    }

    private var symbol: String {
        if file.isImage { return "photo" }
        if file.isMovie { return "film" }
        if file.type.conforms(to: .pdf) { return "doc.richtext" }
        if file.type.conforms(to: .archive) { return "doc.zipper" }
        if file.type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }
}

// MARK: - Note

private struct NoteView: View {
    let pending: Int
    @Binding var note: FileNote?

    var body: some View {
        Group {
            if pending > 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Adding \(pending) item(s)…")
                }
                .modifier(Capsuled())
            } else if let note {
                Label(note.text, systemImage: note.isError ? "exclamationmark.circle" : "checkmark.circle.fill")
                    .modifier(Capsuled())
            }
        }
        .animation(.spring(duration: 0.3), value: note)
        .animation(.spring(duration: 0.3), value: pending > 0)
        .allowsHitTesting(false)
        .onChange(of: note) { _, current in
            guard let current else { return }
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                if note == current { note = nil }
            }
        }
    }
}

private struct Capsuled: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .padding(.bottom, 14)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
