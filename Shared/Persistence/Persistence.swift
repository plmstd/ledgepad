import Foundation
import SwiftData
import os

enum SyncMode: Equatable {
    /// Local store, synced with the private CloudKit database by `TabSync`.
    case cloudKit
    /// Local store only (no iCloud entitlement or container).
    case localOnly
    /// Last-resort fallback if the store on disk could not be opened.
    case inMemory
}

struct PersistenceSetup {
    let container: ModelContainer
    let mode: SyncMode
    let cloudKitContainerIdentifier: String?
}

enum Persistence {
    static let schema = Schema([ScratchTab.self])
    private static let logger = Logger(subsystem: "Ledgepad", category: "Persistence")

    /// `iCloud.<bundle-id>` by default, configured via `CLOUDKIT_CONTAINER_ID` in project.yml.
    static var cloudKitContainerIdentifier: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "LedgepadCloudKitContainer") as? String,
              !id.isEmpty, !id.contains("$(") else { return nil }
        return id
    }

    /// Creates the model container. Never throws and never crashes: if the store on disk cannot be
    /// opened, the app falls back to memory.
    ///
    /// The store is always local. Up to version 1.5.19 SwiftData mirrored the same file to CloudKit
    /// itself; it opens as a local store just the same, with all tabs.
    static func makeContainer(cloudKitAllowed: Bool, inMemory: Bool = false) -> PersistenceSetup {
        if inMemory {
            return PersistenceSetup(container: makeInMemoryContainer(), mode: .inMemory, cloudKitContainerIdentifier: nil)
        }
        do {
            let config = ModelConfiguration("Ledgepad", schema: schema, url: try storeURL(), cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: config)
            let containerID = cloudKitAllowed ? cloudKitContainerIdentifier : nil
            return PersistenceSetup(container: container, mode: containerID == nil ? .localOnly : .cloudKit, cloudKitContainerIdentifier: containerID)
        } catch {
            logger.fault("Could not open the local store, using an in-memory store: \(error.localizedDescription, privacy: .public)")
            return PersistenceSetup(container: makeInMemoryContainer(), mode: .inMemory, cloudKitContainerIdentifier: nil)
        }
    }

    static func makeInMemoryContainer() -> ModelContainer {
        let config = ModelConfiguration("Ledgepad", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: config)
        } catch {
            fatalError("Unable to create an in-memory SwiftData container: \(error)")
        }
    }

    /// `Application Support/Ledgepad/Ledgepad.store` (inside the sandbox container on macOS).
    static func storeURL() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = base.appendingPathComponent("Ledgepad", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("Ledgepad.store")
    }
}
