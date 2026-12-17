import CloudKit
import Foundation
import Observation

/// Observes whether iCloud sync is actually active (for the info line in Settings).
@MainActor
@Observable
final class CloudStatusMonitor {
    enum Status: Equatable {
        case checking
        case active
        case noAccount
        case restricted
        case temporarilyUnavailable
        case unknown
        case localOnly
    }

    private(set) var status: Status
    @ObservationIgnored private let mode: SyncMode
    @ObservationIgnored private let containerIdentifier: String?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(setup: PersistenceSetup) {
        mode = setup.mode
        containerIdentifier = setup.cloudKitContainerIdentifier
        status = setup.mode == .cloudKit ? .checking : .localOnly
        if mode == .cloudKit {
            observer = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            }
        }
    }

    func refresh() async {
        // Only touch CKContainer when the store really runs with CloudKit –
        // creating a CKContainer without the entitlement would crash.
        guard mode == .cloudKit, let containerIdentifier else {
            status = .localOnly
            return
        }
        do {
            switch try await CKContainer(identifier: containerIdentifier).accountStatus() {
            case .available: status = .active
            case .noAccount: status = .noAccount
            case .restricted: status = .restricted
            case .temporarilyUnavailable: status = .temporarilyUnavailable
            case .couldNotDetermine: status = .unknown
            @unknown default: status = .unknown
            }
        } catch {
            status = .unknown
        }
    }

    var isSyncing: Bool { status == .active }

    var localizedDescription: String {
        switch status {
        case .checking: String(localized: "Checking iCloud…")
        case .active: String(localized: "iCloud sync active")
        case .noAccount: String(localized: "Local only – not signed in to iCloud")
        case .restricted: String(localized: "Local only – iCloud is restricted")
        case .temporarilyUnavailable: String(localized: "iCloud temporarily unavailable")
        case .unknown: String(localized: "iCloud status unknown")
        case .localOnly: String(localized: "Local only")
        }
    }

    var symbolName: String {
        switch status {
        case .active: "checkmark.icloud"
        case .checking: "icloud"
        default: "icloud.slash"
        }
    }
}
