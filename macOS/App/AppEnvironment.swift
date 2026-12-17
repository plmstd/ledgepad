import AppKit
import KeyboardShortcuts
import Observation
import Security

extension KeyboardShortcuts.Name {
    /// Global hotkey to show/hide the window. Default: ⌃⌥Space.
    static let toggleMainWindow = Self("toggleMainWindow", default: .init(.space, modifiers: [.control, .option]))
}

/// Transient UI state shared by the window, the menu commands and the status item.
@MainActor
@Observable
final class UIState {
    var isHistoryPresented = false
    /// Notes (the tabs) or Files, switched in the tab bar.
    var section: AppSection = .notes
    /// Bumped to move the keyboard focus to the files grid.
    var filesFocusRequest = 0
    /// Set to open the "Add Files" panel (File › Add Files…).
    var isChoosingFiles = false
}

enum AppSection {
    case notes, files
}

/// Long-lived objects of the Mac app.
@MainActor
final class AppEnvironment {
    let persistence: PersistenceSetup
    let store: TabStore
    /// Photos, videos and other files (Files section).
    let files: FileStore
    /// Copies dropped, pasted and chosen files into `files`.
    let fileImports: FileImportQueue
    /// Drags files out of the grid (moving them out).
    let fileDragOut: FileDragOut
    let cloudStatus: CloudStatusMonitor
    /// iCloud sync (`nil` without iCloud).
    let sync: TabSync?
    /// This Mac and the other devices (`nil` without iCloud).
    var devices: DeviceRegistry? { sync?.devices }
    let loginItem: LoginItemController
    let updates = UpdateController()
    let ui = UIState()
    let settings = AppSettings()
    let editor = EditorBridge()

    init() {
        #if DEBUG
        if CloudKitSchemaInitializer.isRequested { Self.initializeCloudKitSchemaAndExit() }
        #endif
        // `-LedgepadInMemoryStore YES` runs the app without touching the store on disk (debugging).
        let inMemory = UserDefaults.standard.bool(forKey: "LedgepadInMemoryStore")
        let setup = Persistence.makeContainer(cloudKitAllowed: Self.hasCloudKitEntitlement, inMemory: inMemory)
        persistence = setup
        store = TabStore(context: setup.container.mainContext)
        cloudStatus = CloudStatusMonitor(setup: setup)
        let filesDirectory = inMemory ? nil : try? FileStore.defaultDirectory()
        files = FileStore(directory: filesDirectory
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Files-\(UUID().uuidString)", isDirectory: true))
        fileImports = FileImportQueue(files: files)
        fileDragOut = FileDragOut(files: files)
        let store = store
        let files = files
        sync = setup.cloudKitContainerIdentifier.map {
            TabSync(containerIdentifier: $0, store: store, files: files, devices: DeviceRegistry())
        }
        loginItem = LoginItemController()
    }

    #if DEBUG
    /// `-LedgepadInitializeCloudKitSchema YES`: pushes the schema to CloudKit Development and quits.
    private static func initializeCloudKitSchemaAndExit() -> Never {
        guard hasCloudKitEntitlement else {
            print("CloudKit schema: FAILED – this build has no iCloud entitlement (sign it with your team).")
            exit(1)
        }
        do {
            try CloudKitSchemaInitializer.run()
            print("CloudKit schema: OK – record types created in the Development environment.")
            exit(0)
        } catch {
            print("CloudKit schema: FAILED – \(error)")
            exit(1)
        }
    }
    #endif

    /// Unsigned / ad-hoc builds have no iCloud entitlement; CloudKit must not be touched then.
    static var hasCloudKitEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil)
        else { return false }
        return (value as? [String])?.contains("CloudKit") ?? false
    }
}
