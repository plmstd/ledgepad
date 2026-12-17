import AppKit
import UniformTypeIdentifiers

/// Dragging files out of the grid, done with AppKit file promises so the files keep their exact
/// names (SwiftUI's `onDrag` makes "photo.jpg" into "photo.jpeg" or "photo.jpg.jpeg").
///
/// Files works like a clipboard: once the Finder or another app has written a file, it is deleted
/// here and on the other devices. With ⌥ held at the drop it stays.
@MainActor
final class FileDragOut: NSObject, NSDraggingSource {
    private let files: FileStore
    private(set) var isDragging = false

    init(files: FileStore) {
        self.files = files
    }

    /// Starts a drag of `targets` from the mouse event that is being handled right now.
    func begin(_ targets: [StashedFile]) {
        guard !isDragging,
              let event = NSApp.currentEvent, event.type == .leftMouseDragged,
              let view = event.window?.contentView else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        var items: [NSDraggingItem] = []
        for (index, file) in targets.enumerated() {
            guard let url = files.localURL(of: file.id) else { continue }
            let provider = Promise(fileType: file.typeIdentifier, delegate: PromiseWriter.shared)
            provider.userInfo = Promise.Info(id: file.id, name: file.name, source: url, onDelivered: { [weak self] id in
                self?.delivered(id)
            })
            let item = NSDraggingItem(pasteboardWriter: provider)
            let offset = CGFloat(min(index, 4)) * 6
            item.setDraggingFrame(
                NSRect(x: point.x - 32 + offset, y: point.y - 32 - offset, width: 64, height: 64),
                contents: image(for: file)
            )
            items.append(item)
        }
        guard !items.isEmpty else { return }
        isDragging = true
        let session = view.beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    private func delivered(_ id: UUID) {
        guard !NSEvent.modifierFlags.contains(.option) else { return }
        // Kept on disk a little longer, in case the other side reads it again.
        files.delete(id, keepingLocalCopyFor: .seconds(600))
    }

    private func image(for file: StashedFile) -> NSImage {
        if let url = files.thumbnailURL(of: file.id), let image = NSImage(contentsOf: url) { return image }
        if let url = files.localURL(of: file.id) { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSWorkspace.shared.icon(for: file.type)
    }

    // MARK: - NSDraggingSource

    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Not onto Ledgepad itself: a file dropped back onto the grid simply stays.
        context == .outsideApplication ? [.copy, .move, .generic] : []
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { isDragging = false }
    }
}

/// A file promise that also carries Ledgepad's own marker type (see `FileImport.isOwn`).
private final class Promise: NSFilePromiseProvider {
    struct Info {
        let id: UUID
        let name: String
        let source: URL
        let onDelivered: @MainActor (UUID) -> Void
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [NSPasteboard.PasteboardType(FileImport.ownTypeIdentifier)]
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type.rawValue == FileImport.ownTypeIdentifier {
            return (userInfo as? Info)?.id.uuidString
        }
        return super.pasteboardPropertyList(forType: type)
    }
}

/// Writes promised files: copies them to where they were dropped, then reports the delivery.
private final class PromiseWriter: NSObject, NSFilePromiseProviderDelegate {
    static let shared = PromiseWriter()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (provider.userInfo as? Promise.Info)?.name ?? "File"
    }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue {
        queue
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let info = provider.userInfo as? Promise.Info else {
            completionHandler(CocoaError(.fileNoSuchFile))
            return
        }
        do {
            try FileManager.default.copyItem(at: info.source, to: url)
            completionHandler(nil)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { info.onDelivered(info.id) }
            }
        } catch {
            completionHandler(error)
        }
    }
}
