import Foundation
import UniformTypeIdentifiers

/// A photo, video or any other file put down for a short while (the "Files" section). Files are only
/// ever added or deleted, never changed, so syncing them needs no merging.
struct StashedFile: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    /// Uniform type identifier, e.g. `public.heic` or `com.apple.quicktime-movie`.
    var typeIdentifier: String
    var size: Int64
    var createdAt: Date
    /// System fields of the record in iCloud (`nil`: not in iCloud yet).
    var systemFields: Data?
    var hasThumbnail: Bool

    var type: UTType { UTType(typeIdentifier) ?? .data }
    var isImage: Bool { type.conforms(to: .image) }
    var isMovie: Bool { type.conforms(to: .movie) || type.conforms(to: .video) }
    var isInCloud: Bool { systemFields != nil }
}

/// What is happening with a file right now, for the list and the grid.
enum FileStatus: Equatable {
    /// On this device and in iCloud.
    case ready
    /// On this device, not in iCloud yet.
    case waitingToUpload
    case uploading(Double)
    /// Only in iCloud: loads automatically (small files) or when tapped.
    case inCloud
    case downloading(Double)
    /// The last upload or download failed; shown until the next attempt.
    case failed(String)
}
