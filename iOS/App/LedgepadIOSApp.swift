import Observation
import SwiftUI
import UIKit

/// The two sections of the app (switcher at the bottom).
enum AppSection: Hashable {
    case notes, files
}

/// Transient UI state (sheets, section).
@MainActor
@Observable
final class UIState {
    var section: AppSection = .notes
    var isHistoryPresented = false
    var isSettingsPresented = false
}

/// Long-lived objects of the iOS app.
@MainActor
final class AppEnvironment {
    let persistence: PersistenceSetup
    let store: TabStore
    /// Photos, videos and other files (Files section).
    let files: FileStore
    let cloudStatus: CloudStatusMonitor
    /// iCloud sync (`nil` without iCloud).
    let sync: TabSync?
    /// This device and the others (`nil` without iCloud).
    var devices: DeviceRegistry? { sync?.devices }
    let settings = AppSettings()
    let editor = EditorBridge()
    let ui = UIState()

    init() {
        // `-LedgepadInMemoryStore YES` runs the app without touching the store on disk (debugging).
        let inMemory = UserDefaults.standard.bool(forKey: "LedgepadInMemoryStore")
        let setup = Persistence.makeContainer(cloudKitAllowed: Self.hasCloudKitEntitlement, inMemory: inMemory)
        persistence = setup
        store = TabStore(context: setup.container.mainContext)
        // In-memory runs (debugging) get a fresh, temporary folder.
        let filesDirectory = inMemory ? nil : try? FileStore.defaultDirectory()
        files = FileStore(directory: filesDirectory
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Files-\(UUID().uuidString)", isDirectory: true))
        cloudStatus = CloudStatusMonitor(setup: setup)
        let store = store
        let files = files
        sync = setup.cloudKitContainerIdentifier.map {
            TabSync(containerIdentifier: $0, store: store, files: files, devices: DeviceRegistry(sharedDefaults: SharedInbox.defaults))
        }
        #if DEBUG
        DemoContent.seedIfRequested(into: store)
        DemoContent.seedFilesIfRequested(into: files)
        DemoContent.simulateRemoteEditsIfRequested(store: store)
        #endif
        store.purgeExpiredTabs()
        adoptSharedFiles()
    }

    /// Files shared to Ledgepad from other apps (share extension), before iCloud lists them.
    func adoptSharedFiles() {
        guard persistence.mode != .inMemory, let inbox = SharedInbox.directory else { return }
        files.adoptFiles(fromInbox: inbox)
    }

    /// Unsigned builds (`CODE_SIGNING_ALLOWED=NO`, e.g. simulator builds from the command line) have no
    /// iCloud entitlement; touching CloudKit would crash them. iOS has no API to read the own
    /// entitlements, so the build setting is passed in through Info.plist.
    static var hasCloudKitEntitlement: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "LedgepadCodeSigningAllowed") as? String) != "NO"
    }
}

/// Owns the environment.
@MainActor
final class IOSAppDelegate: NSObject, UIApplicationDelegate {
    let environment = AppEnvironment()
}

@main
struct LedgepadIOSApp: App {
    @UIApplicationDelegateAdaptor(IOSAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    private var environment: AppEnvironment { appDelegate.environment }

    var body: some Scene {
        WindowGroup {
            RootView(environment: environment)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                environment.store.reload()
                environment.store.purgeExpiredTabs()
                environment.adoptSharedFiles()
                environment.sync?.setActive(true)
            } else {
                environment.store.saveNow()
                environment.sync?.setActive(false)
                if phase == .background, let sync = environment.sync {
                    // Finish sending what was just typed (and a running upload, as far as the time
                    // iOS gives allows) before iOS suspends the app. An unfinished upload starts over
                    // next time.
                    var task = UIBackgroundTaskIdentifier.invalid
                    task = UIApplication.shared.beginBackgroundTask {
                        UIApplication.shared.endBackgroundTask(task)
                        task = .invalid
                    }
                    Task {
                        await sync.sendNow()
                        if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
                    }
                }
            }
        }
        .commands {
            // Hardware keyboard (iPad).
            CommandGroup(replacing: .newItem) {
                Button("New Tab") { environment.store.newTab(); environment.editor.focus() }
                    .keyboardShortcut("t")
                Button("Close Tab") { environment.store.closeSelectedTab() }
                    .keyboardShortcut("w")
                Button("Reopen Closed Tab") { environment.store.reopenLastClosedTab() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Show History") { environment.ui.isHistoryPresented = true }
                    .keyboardShortcut("y")
            }
            CommandMenu("Tabs") {
                Button("Show Next Tab") { environment.store.selectNextTab() }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                Button("Show Previous Tab") { environment.store.selectPreviousTab() }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button("Sync Now") { environment.sync?.syncNow() }
                    .keyboardShortcut("r")
                    .disabled(environment.sync == nil)
                Button("Zoom In") { environment.settings.zoomIn() }
                    .keyboardShortcut("+")
                Button("Zoom Out") { environment.settings.zoomOut() }
                    .keyboardShortcut("-")
                Button("Actual Size") { environment.settings.resetZoom() }
                    .keyboardShortcut("0")
            }
        }
    }
}
