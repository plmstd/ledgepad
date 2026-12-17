import CoreGraphics
import Foundation
import SwiftData

#if DEBUG
/// `-LedgepadSeedDemo YES` (with `-LedgepadInMemoryStore YES`): sample text for screenshots and manual tests.
@MainActor
enum DemoContent {
    static let sample = """
    Deploy notes
    ssh deploy@staging.example.com
    export API_KEY=sk-test-1234567890abcdef
        indented line with trailing spaces   

    curl -s https://api.example.com/v1/health | jq .
    A long line that wraps around because it is much wider than the window, to check that soft-wrapped lines keep a single line number.
    Done.
    """

    /// `-LedgepadSlowFeedback YES`: copy confirmations stay much longer (for screenshots).
    static var feedbackScale: Double {
        UserDefaults.standard.bool(forKey: "LedgepadSlowFeedback") ? 6 : 1
    }

    static func seedIfRequested(into store: TabStore) {
        guard UserDefaults.standard.bool(forKey: "LedgepadSeedDemo") else { return }
        store.reload()
        if let tab = store.selectedTab { store.updateContent(of: tab.id, to: sample) }
        _ = store.newTab(content: "Second tab\nwith two lines")
        // `-LedgepadSeedDemoTabs N` adds more tabs (to check the tab bar overflow).
        let extra = UserDefaults.standard.integer(forKey: "LedgepadSeedDemoTabs")
        for number in 0..<max(extra, 0) {
            _ = store.newTab(content: "Extra tab \(number + 3)")
        }
        if let first = store.openTabs.first { store.select(first.id) }
    }

    /// `-LedgepadSeedDemoFiles YES` (with `-LedgepadInMemoryStore YES`): a few generated pictures and
    /// documents in Files.
    static func seedFilesIfRequested(into files: FileStore) {
        guard UserDefaults.standard.bool(forKey: "LedgepadSeedDemoFiles"), files.files.isEmpty else { return }
        Task {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DemoFiles-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let pictures: [(String, [CGFloat], [CGFloat])] = [
                ("Whiteboard.jpg", [0.95, 0.93, 0.88], [0.55, 0.62, 0.70]),
                ("Sunset.jpg", [0.98, 0.55, 0.25], [0.30, 0.20, 0.55]),
                ("Beach.jpg", [0.20, 0.65, 0.90], [0.95, 0.85, 0.60]),
            ]
            var urls: [URL] = []
            let notes = folder.appendingPathComponent("Wi-Fi password.txt")
            try? "Guest network\nledgepad-guest / correct-horse".write(to: notes, atomically: true, encoding: .utf8)
            urls.append(notes)
            for (name, top, bottom) in pictures {
                let url = folder.appendingPathComponent(name)
                if let image = gradient(top: top, bottom: bottom), let data = Thumbnail.jpeg(from: image) {
                    try? data.write(to: url)
                    urls.append(url)
                }
            }
            for url in urls {
                _ = try? await files.add(contentsOf: url, moving: true)
            }
        }
    }

    private static func gradient(top: [CGFloat], bottom: [CGFloat]) -> CGImage? {
        let width = 1200, height = 900
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(),
                                        colorComponents: top + [1] + bottom + [1], locations: [0, 1], count: 2)
        else { return nil }
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: CGFloat(width), y: 0), options: [])
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
        context.fillEllipse(in: CGRect(x: 480, y: 330, width: 240, height: 240))
        return context.makeImage()
    }

    /// `-LedgepadDebugRemoteEdits YES`: every 3 seconds, a line is added at the top of the selected tab
    /// as if another device had saved it to iCloud, to check updates, cursor position and merging
    /// without a second device.
    static func simulateRemoteEditsIfRequested(store: TabStore) {
        guard UserDefaults.standard.bool(forKey: "LedgepadDebugRemoteEdits") else { return }
        Task { @MainActor in
            var count = 0
            while true {
                try? await Task.sleep(for: .seconds(3))
                guard let tab = store.selectedTab, var remote = store.cloudValues(of: tab.id) else { continue }
                count += 1
                remote.content = "Remote edit \(count)\n" + (tab.cloud?.content ?? tab.content)
                store.cloudChanged(tab.id, to: remote)
            }
        }
    }
}
#endif
