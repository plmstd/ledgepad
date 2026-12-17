import Foundation

/// Start offsets (UTF-16) of all logical lines of a text, for fast line-number lookups.
///
/// Line terminators match `NSString` paragraph semantics: `\n`, `\r`, `\r\n`, U+0085, U+2028, U+2029.
/// A text ending with a terminator has an additional, empty last line (like every text editor shows it).
struct LineIndex: Equatable, Sendable {
    /// UTF-16 offset where each line starts. Never empty: an empty text has one line starting at 0.
    let lineStarts: [Int]
    /// UTF-16 length of the indexed text.
    let length: Int

    init(_ text: String) {
        var starts = [0]
        var offset = 0
        var previousWasCR = false
        for unit in text.utf16 {
            offset += 1
            switch unit {
            case 0x0A: // \n
                if previousWasCR {
                    starts[starts.count - 1] = offset // \r\n is one terminator
                } else {
                    starts.append(offset)
                }
                previousWasCR = false
            case 0x0D: // \r
                starts.append(offset)
                previousWasCR = true
            case 0x85, 0x2028, 0x2029:
                starts.append(offset)
                previousWasCR = false
            default:
                previousWasCR = false
            }
        }
        lineStarts = starts
        length = offset
    }

    var lineCount: Int { lineStarts.count }

    /// Zero-based index of the line containing the UTF-16 offset (clamped to the text).
    func lineIndex(containing offset: Int) -> Int {
        let target = min(max(offset, 0), length)
        // Last line start <= target (binary search).
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= target {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    /// One-based line number for the UTF-16 offset.
    func lineNumber(at offset: Int) -> Int {
        lineIndex(containing: offset) + 1
    }
}
