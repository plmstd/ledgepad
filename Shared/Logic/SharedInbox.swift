import Foundation

/// Where the share extension (iPhone, "Share > Ledgepad") leaves files for the app: a `FileStore`
/// folder in the app group's container. The app takes them over (`FileStore.adoptFiles(fromInbox:)`)
/// when it becomes active.
enum SharedInbox {
    /// `group.<bundle id>`, configured via `APP_GROUP_ID` in project.yml.
    static var appGroup: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "LedgepadAppGroup") as? String,
              !id.isEmpty, !id.contains("$(") else { return nil }
        return id
    }

    /// Settings the app shares with the extension (`nil` where there is no app group).
    static var defaults: UserDefaults? {
        #if os(iOS)
        appGroup.flatMap(UserDefaults.init(suiteName:))
        #else
        nil
        #endif
    }

    /// Bool in `defaults`: Ledgepad is used on another device too (`DeviceRegistry`). Without one,
    /// shared files stay on this device instead of being uploaded. Missing: upload.
    static let hasOtherDevicesKey = "HasOtherDevices"

    /// `nil` where there is no app group (the Mac, unsigned builds).
    static var directory: URL? {
        #if os(iOS)
        guard let appGroup,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        let directory = container.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
        #else
        return nil
        #endif
    }
}
