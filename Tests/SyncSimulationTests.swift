import Foundation
import SwiftData
import Testing

/// iCloud for the tests: one record per tab with a version number. A save goes through only if it
/// names the current version, like CloudKit's `.ifServerRecordUnchanged`; otherwise the current
/// record comes back.
@MainActor
final class FakeCloud {
    private(set) var records: [UUID: CloudTab] = [:]

    enum SaveResult {
        case saved(CloudTab)
        case refused(current: CloudTab)
    }

    static func version(of tab: CloudTab?) -> Int {
        tab?.systemFields.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
    }

    func save(_ id: UUID, _ tab: CloudTab) -> SaveResult {
        let current = records[id]
        guard Self.version(of: tab) == Self.version(of: current) else { return .refused(current: current!) }
        var saved = tab
        saved.systemFields = Data(String(Self.version(of: current) + 1).utf8)
        records[id] = saved
        return .saved(saved)
    }
}

/// A device with its own store, syncing the way `TabSync` does: sending and fetching one after the
/// other; while a save is on its way, typing goes on.
@MainActor
final class SimulatedDevice {
    let container = Persistence.makeInMemoryContainer()
    let store: TabStore
    private var inFlight: [(UUID, CloudTab)] = []

    init() {
        store = TabStore(context: container.mainContext)
    }

    var isSending: Bool { !inFlight.isEmpty }

    func text(of id: UUID) -> String { store.cloudValues(of: id)?.content ?? "" }

    func setText(_ text: String, of id: UUID) { store.updateContent(of: id, to: text) }

    /// The save request leaves (with the text as it is now).
    func startSending() {
        inFlight = store.unsyncedTabIDs().compactMap { id in store.cloudValues(of: id).map { (id, $0) } }
    }

    /// The request arrives in iCloud, the answer comes back.
    func finishSending(to cloud: FakeCloud) {
        for (id, values) in inFlight {
            switch cloud.save(id, values) {
            case let .saved(saved): store.cloudSaved(id, as: saved)
            case let .refused(current): store.cloudChanged(id, to: current)
            }
        }
        inFlight = []
    }

    func fetch(from cloud: FakeCloud) {
        for (id, record) in cloud.records where FakeCloud.version(of: store.cloudValues(of: id)) != FakeCloud.version(of: record) {
            store.cloudChanged(id, to: record)
        }
    }

    /// Sends and fetches until nothing is left.
    func settle(with cloud: FakeCloud) {
        for _ in 0..<20 {
            if isSending { finishSending(to: cloud) }
            fetch(from: cloud)
            startSending()
            if !isSending { return }
        }
    }
}

@MainActor
@Suite("Sync: two devices typing at the same time")
struct SyncSimulationTests {
    enum Place { case ownLines, sameLine, newLines }

    struct Outcome {
        var texts: [String]
        var server: String
        var missing: [String]
        var revived: [String]
        var doubled: [String]
    }

    /// Two devices type words (`a1`, `b7`, …) into one tab and delete some of their own words again,
    /// with saves, answers and fetches happening at random moments in between.
    func run(seed: UInt64, place: Place, steps: Int = 300) -> Outcome {
        var random = SeededRandom(seed: seed)
        let cloud = FakeCloud()
        let devices = [SimulatedDevice(), SimulatedDevice()]
        let names = ["a", "b"]
        let id = devices[0].store.openTabs[0].id
        devices[0].setText(place == .ownLines ? "\n" : "", of: id)
        devices[0].settle(with: cloud)
        devices[1].settle(with: cloud)

        var typed: [Set<String>] = [[], []]
        var deleted: [Set<String>] = [[], []]
        var counter = 0
        for _ in 0..<steps {
            let d = Int(random.next() % 2)
            let device = devices[d]
            switch random.next() % 10 {
            case 0...4: // type a word
                counter += 1
                let word = "\(names[d])\(counter)"
                var lines = device.text(of: id).components(separatedBy: "\n")
                switch place {
                case .ownLines: lines[d] += lines[d].isEmpty ? word : " " + word
                case .sameLine: lines[0] += lines[0].isEmpty ? word : " " + word
                case .newLines: lines.append(word)
                }
                device.setText(lines.joined(separator: "\n"), of: id)
                typed[d].insert(word)
            case 5: // delete one of its own words
                let lines = device.text(of: id).components(separatedBy: "\n").map { $0.components(separatedBy: " ") }
                guard let word = typed[d].subtracting(deleted[d]).sorted().first(where: { word in lines.contains { $0.contains(word) } }) else { continue }
                device.setText(lines.map { $0.filter { $0 != word }.joined(separator: " ") }.joined(separator: "\n"), of: id)
                deleted[d].insert(word)
            case 6, 7:
                if device.isSending { device.finishSending(to: cloud) } else { device.startSending() }
            default:
                if !device.isSending { device.fetch(from: cloud) }
            }
        }
        for _ in 0..<3 { for device in devices { device.settle(with: cloud) } }

        let server = cloud.records[id]?.content ?? ""
        let words = server.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        let kept = typed[0].subtracting(deleted[0]).union(typed[1].subtracting(deleted[1]))
        let gone = deleted[0].union(deleted[1])
        return Outcome(
            texts: devices.map { $0.text(of: id) },
            server: server,
            missing: kept.filter { !words.contains($0) }.sorted(),
            revived: gone.filter { words.contains($0) }.sorted(),
            doubled: Set(words.filter { word in words.filter { $0 == word }.count > 1 }).sorted()
        )
    }

    @Test(arguments: 0..<40)
    func typingInOwnLinesKeepsEverythingAndNothingComesBack(seed: UInt64) {
        let outcome = run(seed: seed, place: .ownLines)
        #expect(outcome.texts == [outcome.server, outcome.server])
        #expect(outcome.missing == [])
        #expect(outcome.revived == [])
        #expect(outcome.doubled == [])
    }

    @Test(arguments: 0..<40)
    func addingLinesAtTheSameTimeKeepsEverything(seed: UInt64) {
        let outcome = run(seed: seed, place: .newLines)
        #expect(outcome.texts == [outcome.server, outcome.server])
        #expect(outcome.missing == [])
        #expect(outcome.revived == [])
    }

    /// Typing in the same line at the same time keeps both versions of the line, so a word deleted on
    /// one device can survive in the other device's version. Nothing typed gets lost.
    @Test(arguments: 0..<40)
    func typingInTheSameLineKeepsEverything(seed: UInt64) {
        let outcome = run(seed: seed, place: .sameLine)
        #expect(outcome.texts == [outcome.server, outcome.server])
        #expect(outcome.missing == [])
    }
}

/// Deterministic random numbers (SplitMix64).
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
