import Foundation
import Observation
import ServiceManagement
import os

/// "Launch at login" via `SMAppService.mainApp`. Enabled by default on first launch.
@MainActor
@Observable
final class LoginItemController {
    private static let configuredKey = "LoginItemConfigured"
    private let logger = Logger(subsystem: "Ledgepad", category: "LoginItem")

    private(set) var status: SMAppService.Status = SMAppService.mainApp.status
    private(set) var lastError: String?

    /// Registered (possibly still waiting for the user's approval in System Settings).
    var isEnabled: Bool { status == .enabled || status == .requiresApproval }
    var requiresApproval: Bool { status == .requiresApproval }

    func refresh() {
        status = SMAppService.mainApp.status
    }

    /// Registers the login item once, on the very first launch (default: on).
    /// Debug builds never do: an unsigned build has its own defaults, so every DerivedData build
    /// counted as a first launch and started at login next to the installed app. They also
    /// remove such a leftover registration of themselves.
    func registerOnFirstLaunchIfNeeded() {
        #if DEBUG
        if SMAppService.mainApp.status == .enabled { setEnabled(false) }
        refresh()
        return
        #else
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.configuredKey) else {
            refresh()
            return
        }
        defaults.set(true, forKey: Self.configuredKey)
        setEnabled(true)
        #endif
    }

    func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = error.localizedDescription
            logger.error("Login item update failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
