import Foundation
import UniformTypeIdentifiers

/// Turns what the photo picker, the clipboard or a drop hands over into files that `FileStore.add`
/// can copy.
enum FileImport {
    /// A file to add. `isTemporary`: a copy in a folder of its own, to be moved and the folder removed.
    struct Item {
        let url: URL
        let isTemporary: Bool
    }

    enum Failure: Error {
        case folder
    }

    /// Copies `source` into a new temporary folder, named `name`.
    static func copyToTemporaryFolder(_ source: URL, name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(FileStore.safeName(name))
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    /// Marks a file dragged out of Ledgepad, so dropping it back onto Ledgepad does nothing.
    static let ownTypeIdentifier = "io.palmstudio.ledgepad.stashed-file"

    static func isOwn(_ provider: NSItemProvider) -> Bool {
        provider.registeredTypeIdentifiers.contains(ownTypeIdentifier)
    }

    /// A file URL (Finder) as it is, otherwise the first data representation (Photos, a browser,
    /// an image or text on the clipboard …) copied to a temporary folder.
    static func load(from provider: NSItemProvider) async -> Item? {
        if let url = await fileURL(from: provider) {
            return Item(url: url, isTemporary: false)
        }
        return await loadRepresentation(from: provider)
    }

    /// The file URL a provider carries (Finder), if any.
    static func fileURL(from provider: NSItemProvider) async -> URL? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url)
            }
        }
    }

    /// The provider's first data representation, copied to a temporary folder.
    static func loadRepresentation(from provider: NSItemProvider) async -> Item? {
        guard let identifier = provider.registeredTypeIdentifiers.first(where: {
            $0 != UTType.fileURL.identifier && $0 != ownTypeIdentifier && UTType($0)?.conforms(to: .data) == true
        }),
              let type = UTType(identifier) else { return nil }
        let suggested = provider.suggestedName
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(for: type) { url, _, _ in
                // The file is only there during this call.
                let copy = url.flatMap { url in
                    try? copyToTemporaryFolder(url, name: name(suggested: suggested, file: url, type: type))
                }
                continuation.resume(returning: copy.map { Item(url: $0, isTemporary: true) })
            }
        }
    }

    /// The name the source gives, else the name of the file it handed over (Photos and many apps
    /// use the original name there), else "Image 2026-12-16 09.47.10.jpeg" and the like.
    static func name(suggested: String?, file: URL?, type: UTType, date: Date = Date()) -> String {
        let fileName = file?.lastPathComponent
        let usableFileName = fileName.flatMap { isMeaningful($0) ? $0 : nil }
        let base = suggested.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            ?? usableFileName.map { ($0 as NSString).deletingPathExtension }
            ?? "\(kind(of: type)) \(date.formatted(.iso8601.year().month().day().dateSeparator(.dash))) \(timeStamp(date))"
        // "IMG_0001.HEIC" has an extension; "Image 1970-01-01 09.47.10" only looks like it has one.
        if let known = UTType(filenameExtension: (base as NSString).pathExtension), !known.isDynamic {
            return base
        }
        let ext = usableFileName.map { ($0 as NSString).pathExtension }.flatMap { $0.isEmpty ? nil : $0 }
            ?? fileExtension(for: type)
        return "\(base).\(ext)"
    }

    /// Temporary copies often get a UUID or a "tmp" name, which says nothing.
    private static func isMeaningful(_ fileName: String) -> Bool {
        let stem = (fileName as NSString).deletingPathExtension
        if stem.isEmpty || stem.hasPrefix(".") || stem.lowercased().hasPrefix("tmp") { return false }
        if UUID(uuidString: stem) != nil { return false }
        let hexOrDash = stem.allSatisfy { $0.isHexDigit || $0 == "-" || $0 == "_" }
        return !(hexOrDash && stem.count >= 16)
    }

    private static func kind(of type: UTType) -> String {
        if type.conforms(to: .image) { return String(localized: "Image") }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return String(localized: "Video") }
        if type.conforms(to: .text) { return String(localized: "Text") }
        return String(localized: "File")
    }

    private static func timeStamp(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d.%02d.%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// Some types have no extension of their own (UTF-8 text, for one): use a parent type's then.
    static func fileExtension(for type: UTType) -> String {
        if let own = type.preferredFilenameExtension { return own }
        for parent in [UTType.plainText, .text, .image, .movie, .audio, .pdf] where type.conforms(to: parent) {
            if let fallback = parent.preferredFilenameExtension { return fallback }
        }
        return "data"
    }

    /// Photos hands out a JPEG as "IMG_0007.jpeg" without telling the original name. Photos taken as
    /// JPEG are called "IMG_0007.JPG", so ".jpg" is the likelier original.
    static func photoName(_ name: String) -> String {
        let file = name as NSString
        guard file.pathExtension.lowercased() == "jpeg" else { return name }
        return file.deletingPathExtension + ".jpg"
    }

    /// Adds one item and removes its temporary folder. Folders are refused.
    @MainActor
    static func add(_ item: Item, to files: FileStore, name: String? = nil) async throws {
        defer {
            if item.isTemporary { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()) }
        }
        let isFolder = (try? item.url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        if isFolder { throw Failure.folder }
        try await files.add(contentsOf: item.url, name: name, moving: item.isTemporary)
    }
}
