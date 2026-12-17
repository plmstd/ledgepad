import CloudKit
import UniformTypeIdentifiers
import SwiftUI
import UIKit

/// "Share > Ledgepad" on the iPhone: puts photos, videos and files into Files and uploads them right
/// away, so they show up on the other devices without opening Ledgepad. Closes by itself when done.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let model = ShareModel()
    private var isClosed = false

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareView(model: model) { [weak self] in self?.close() })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        Task {
            await model.run(providers)
            try? await Task.sleep(for: .milliseconds(model.phase == .failed ? 2500 : 900))
            close()
        }
    }

    /// Also before the upload is done: Ledgepad uploads the rest the next time it opens.
    private func close() {
        guard !isClosed else { return }
        isClosed = true
        extensionContext?.completeRequest(returningItems: nil)
    }
}

@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case adding
        case uploading
        /// Added; `uploaded` is false when it uploads later (no iCloud right now).
        case done(uploaded: Bool)
        /// Added; Ledgepad is used on no other device, so it stays on this one.
        case kept
        case failed
    }

    private(set) var phase = Phase.adding
    private(set) var total = 0
    private(set) var store: FileStore?
    private var added: [UUID] = []

    /// 1-based number of the file being uploaded, and its progress.
    var uploadingNumber: Int {
        guard let store else { return 0 }
        return min(added.filter { store.file(withID: $0)?.isInCloud == true }.count + 1, added.count)
    }

    var uploadProgress: Double? {
        store?.uploads.values.first
    }

    var addedCount: Int { added.count }

    func run(_ providers: [NSItemProvider]) async {
        total = providers.count
        guard let inbox = SharedInbox.directory else {
            phase = .failed
            return
        }
        let store = FileStore(directory: inbox)
        self.store = store
        for provider in providers where !FileImport.isOwn(provider) {
            guard let item = await FileImport.load(from: provider) else { continue }
            let before = Set(store.files.map(\.id))
            // Copies handed out by Photos and other apps (not files from the Files app, which keep their name).
            let name = item.isTemporary && provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                ? FileImport.photoName(item.url.lastPathComponent) : nil
            try? await FileImport.add(item, to: store, name: name)
            added += store.files.map(\.id).filter { !before.contains($0) }
        }
        guard !added.isEmpty else {
            phase = .failed
            return
        }
        guard let containerIdentifier = Persistence.cloudKitContainerIdentifier,
              (Bundle.main.object(forInfoDictionaryKey: "LedgepadCodeSigningAllowed") as? String) != "NO" else {
            phase = .done(uploaded: false)
            return
        }
        // Only this device uses Ledgepad: nothing to upload for (the app uploads once another one shows up).
        if SharedInbox.defaults?.object(forKey: SharedInbox.hasOtherDevicesKey) as? Bool == false {
            phase = .kept
            return
        }
        phase = .uploading
        let transfers = FileTransfers(database: CKContainer(identifier: containerIdentifier).privateCloudDatabase, files: store)
        transfers.schedule()
        await transfers.waitUntilIdle()
        phase = .done(uploaded: added.allSatisfy { store.file(withID: $0)?.isInCloud == true })
    }
}

struct ShareView: View {
    let model: ShareModel
    let close: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(model.phase == .failed ? Color.red : Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                if model.phase == .uploading {
                    ProgressView(value: model.uploadProgress ?? 0)
                        .frame(maxWidth: 220)
                } else if model.phase == .adding {
                    ProgressView()
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.default, value: model.phase)
            .navigationTitle("Ledgepad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: close)
                }
            }
        }
    }

    private var symbol: String {
        switch model.phase {
        case .adding, .uploading: "icloud.and.arrow.up"
        case .done(uploaded: true), .kept: "checkmark.circle"
        case .done(uploaded: false): "tray.and.arrow.down"
        case .failed: "exclamationmark.triangle"
        }
    }

    private var title: String {
        switch model.phase {
        case .adding:
            String(localized: "Adding \(model.total) item(s)…")
        case .uploading:
            String(localized: "Uploading \(model.uploadingNumber) of \(model.addedCount)…")
        case .done, .kept:
            String(localized: "Added to Files")
        case .failed:
            String(localized: "Nothing could be added")
        }
    }

    private var detail: String? {
        switch model.phase {
        case .uploading:
            String(localized: "You can close this. Ledgepad uploads the rest the next time it opens.")
        case .done(uploaded: false):
            String(localized: "Ledgepad uploads it the next time it opens.")
        default:
            nil
        }
    }
}
