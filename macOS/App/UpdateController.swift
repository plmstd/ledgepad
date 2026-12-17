import AppKit
import Observation
import Sparkle

/// Automatic updates via Sparkle. Releases are GitHub releases of plmstd/ledgepad;
/// the feed is `SUFeedURL` in Info.plist (latest release's appcast.xml).
///
/// Ledgepad checks once a day, downloads a new version in the background and installs it
/// as soon as no window is open: the app relaunches into the menu bar, the user notices nothing.
/// If a window stays open, it installs at the latest when the app quits.
///
/// Debug builds don't check unless launched with `-LedgepadEnableUpdater YES`;
/// `-LedgepadFeedURL <url>` points them at another feed and `-LedgepadCheckUpdatesNow YES`
/// checks right away (for testing).
@MainActor
@Observable
final class UpdateController: NSObject {
    @ObservationIgnored private var controller: SPUStandardUpdaterController!
    @ObservationIgnored private var pendingInstall: (() -> Void)?
    @ObservationIgnored private var idleTimer: Timer?
    /// Whether the app may install right now (no window in use).
    @ObservationIgnored var isIdle: () -> Bool = { true }

    private(set) var automaticallyInstalls = true

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        automaticallyInstalls = controller.updater.automaticallyDownloadsUpdates
    }

    /// Called once the app has finished launching.
    func start() {
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "LedgepadEnableUpdater") else { return }
        #endif
        controller.startUpdater()
        #if DEBUG
        // `-LedgepadCheckUpdatesNow YES`: a scheduled-style (silent) check right away, for testing.
        if UserDefaults.standard.bool(forKey: "LedgepadCheckUpdatesNow") {
            controller.updater.checkForUpdatesInBackground()
        }
        #endif
    }

    var canCheckForUpdates: Bool { controller.updater.canCheckForUpdates }

    var versionDescription: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// "Check for Updates…": brings the app forward so Sparkle's window isn't hidden behind other apps.
    func checkForUpdates() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    func setAutomaticallyInstalls(_ enabled: Bool) {
        controller.updater.automaticallyDownloadsUpdates = enabled
        automaticallyInstalls = enabled
    }

    // MARK: - Installing when idle

    private func installIfIdle() {
        guard let install = pendingInstall, isIdle() else { return }
        pendingInstall = nil
        idleTimer?.invalidate()
        idleTimer = nil
        install()
    }

    private func waitForIdle() {
        guard idleTimer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.installIfIdle() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }
}

extension UpdateController: SPUUpdaterDelegate {
    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "LedgepadFeedURL")
        #else
        return nil
        #endif
    }

    /// A downloaded update is ready. Install it right away if no window is open, otherwise
    /// as soon as the user is done (checked every minute) or, at the latest, on quit.
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        MainActor.assumeIsolated {
            pendingInstall = immediateInstallHandler
            installIfIdle()
            if pendingInstall != nil { waitForIdle() }
        }
        return true
    }
}

extension UpdateController: SPUStandardUserDriverDelegate {
    /// Ledgepad lives in the menu bar: don't pop up a window for scheduled checks out of nowhere.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// When Sparkle does show its window (e.g. "Check for Updates…"), bring it to the front.
    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard handleShowingUpdate else { return }
        MainActor.assumeIsolated {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
