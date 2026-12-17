import Foundation

/// One contiguous change between two versions of a text (UTF-16 ranges, like TextKit).
struct TextEdit: Equatable {
    /// Replaced range in the old text.
    var range: NSRange
    var replacement: String

    /// The smallest single edit turning `old` into `new` (common prefix and suffix are kept),
    /// or `nil` if both are equal. Never splits a composed character (emoji, accents).
    static func between(_ old: String, _ new: String) -> TextEdit? {
        guard old != new else { return nil }
        let a = old as NSString, b = new as NSString
        let maxPrefix = min(a.length, b.length)
        var prefix = 0
        while prefix < maxPrefix, a.character(at: prefix) == b.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < maxPrefix - prefix,
              a.character(at: a.length - 1 - suffix) == b.character(at: b.length - 1 - suffix) { suffix += 1 }

        // Widen to whole composed characters (emoji, accents) in both texts.
        for s in [a, b] where prefix < s.length {
            prefix = min(prefix, s.rangeOfComposedCharacterSequence(at: prefix).location)
        }
        suffix = min(suffix, a.length - prefix, b.length - prefix)
        for s in [a, b] {
            let end = s.length - suffix
            guard end > prefix, end < s.length else { continue }
            let sequence = s.rangeOfComposedCharacterSequence(at: end)
            if sequence.location < end { suffix -= NSMaxRange(sequence) - end }
        }
        suffix = max(0, suffix)

        let oldRange = NSRange(location: prefix, length: a.length - prefix - suffix)
        let newRange = NSRange(location: prefix, length: b.length - prefix - suffix)
        return TextEdit(range: oldRange, replacement: b.substring(with: newRange))
    }

    func applied(to text: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: replacement)
    }

    /// Where a selection in `old` ends up in `new`: on an unchanged line it keeps its place on that line;
    /// on a changed line it goes to the line that took its place (same column, as far as it goes).
    static func shift(_ selection: NSRange, from old: String, to new: String) -> NSRange {
        guard old != new else { return selection }
        let oldLines = TextMerge.lines(old), newLines = TextMerge.lines(new)
        let toNew = TextMerge.matches(oldLines, newLines)
        let oldStarts = starts(of: oldLines), newStarts = starts(of: newLines)

        func shift(_ position: Int) -> Int {
            let line = oldStarts.lastIndex { $0 <= position } ?? 0
            let column = position - oldStarts[line]
            if let target = toNew[line] { return newStarts[target] + column }
            // Changed line: the new lines between the unchanged lines around it took its place.
            let previous = (0..<line).last { toNew[$0] != nil }
            let first = previous.map { toNew[$0]! + 1 } ?? 0
            let next = (line..<oldLines.count).first { toNew[$0] != nil }.map { toNew[$0]! } ?? newLines.count
            guard first < next else { return next < newLines.count ? newStarts[next] : (new as NSString).length }
            let target = min(first + line - ((previous ?? -1) + 1), next - 1)
            return newStarts[target] + min(column, newLines[target].utf16.count)
        }

        let start = shift(selection.location)
        let end = max(start, shift(NSMaxRange(selection)))
        return NSRange(location: start, length: end - start)
    }

    /// UTF-16 offset where each line starts.
    private static func starts(of lines: [Substring]) -> [Int] {
        var result: [Int] = [], offset = 0
        for line in lines {
            result.append(offset)
            offset += line.utf16.count + 1
        }
        return result
    }
}

/// Merges two versions of a text that were both changed from a common version, line by line.
///
/// Lines changed on only one side are taken from that side. Lines added on both sides at the same
/// place are all kept (the same line added on both sides only once). If both sides changed the same
/// line differently, both versions are kept, one below the other (local first). Nothing typed on
/// either side is ever dropped.
enum TextMerge {
    static func merge(base: String, local: String, remote: String) -> String {
        if local == remote || remote == base { return local }
        if local == base { return remote }
        let b = lines(base), l = lines(local), r = lines(remote)
        let toLocal = matches(b, l), toRemote = matches(b, r)
        let localInserts = insertions(toLocal, l), remoteInserts = insertions(toRemote, r)
        var result: [Substring] = []
        for gap in 0...b.count {
            result += union(localInserts[gap], remoteInserts[gap])
            // A line of the common version stays only if neither side removed (or changed) it.
            if gap < b.count, toLocal[gap] != nil, toRemote[gap] != nil { result.append(b[gap]) }
        }
        return result.joined(separator: "\n")
    }

    /// Both texts in one, without a common version to compare with: the lines they share once, and
    /// the lines only one of them has at their place.
    static func union(_ a: String, _ b: String) -> String {
        a == b ? a : union(lines(a), lines(b)).joined(separator: "\n")
    }

    static func lines(_ text: String) -> [Substring] {
        text.split(separator: "\n", omittingEmptySubsequences: false)
    }

    /// For each line of `old`, the index of the same line in `new`, or `nil` if it was removed or changed.
    static func matches(_ old: [Substring], _ new: [Substring]) -> [Int?] {
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): inserted.insert(offset)
            }
        }
        var result = [Int?](repeating: nil, count: old.count)
        var next = 0
        for index in old.indices where !removed.contains(index) {
            while inserted.contains(next) { next += 1 }
            result[index] = next
            next += 1
        }
        return result
    }

    /// The lines `new` added, by place: `[i]` holds the lines added right before line `i` of the old
    /// text (right after the last line kept before it), the last entry those added at the end.
    private static func insertions(_ toNew: [Int?], _ new: [Substring]) -> [[Substring]] {
        var result = [[Substring]](repeating: [], count: toNew.count + 1)
        var next = 0, gap = 0
        for (index, match) in toNew.enumerated() {
            guard let match else { continue }
            result[gap] += new[next..<match]
            next = match + 1
            gap = index + 1
        }
        result[gap] += new[next...]
        return result
    }

    private static func union(_ a: [Substring], _ b: [Substring]) -> [Substring] {
        if a.isEmpty { return b }
        if b.isEmpty || a == b { return a }
        let toB = matches(a, b)
        var result: [Substring] = [], next = 0
        for (index, line) in a.enumerated() {
            if let match = toB[index] {
                result += b[next..<match]
                next = match + 1
            }
            result.append(line)
        }
        result += b[next...]
        return result
    }
}
