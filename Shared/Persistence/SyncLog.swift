import Foundation
import os

/// What the iCloud sync did (`TabSync`), written to `Library/Caches/Sync.log` with millisecond
/// timestamps, so the files of two devices can be laid side by side. Also goes to the unified log
/// (subsystem "Ledgepad", category "Sync").
///
/// Mac: `~/Library/Containers/io.palmstudio.ledgepad/Data/Library/Caches/Sync.log`.
/// iPhone: `xcrun devicectl device copy from --device <id> --domain-type appDataContainer
/// --domain-identifier io.palmstudio.ledgepad --source Library/Caches/Sync.log --destination <file>`.
@MainActor
enum SyncLog {
    private static let logger = Logger(subsystem: "Ledgepad", category: "Sync")
    private static let maxSize = 2_000_000

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static let fileURL: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let url = caches.appendingPathComponent("Sync.log")
        trimIfNeeded(url)
        return url
    }()

    private static let handle: FileHandle? = {
        guard let url = fileURL else { return nil }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        return handle
    }()

    static func write(_ message: String) {
        logger.info("\(message, privacy: .public)")
        let line = "\(formatter.string(from: Date())) \(message)\n"
        try? handle?.write(contentsOf: Data(line.utf8))
    }

    /// Keeps the newer half once the file gets large.
    private static func trimIfNeeded(_ url: URL) {
        guard let data = try? Data(contentsOf: url), data.count > maxSize else { return }
        try? data.suffix(maxSize / 2).write(to: url)
    }
}
