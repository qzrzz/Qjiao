import Foundation

/// 源码行号：1-based，供编辑器与预览按内容对齐。
nonisolated enum MarkdownSourceLine {
    static func starts(in text: String) -> [Int] {
        var starts = [0]
        let ns = text as NSString
        let length = ns.length
        var index = 0
        while index < length {
            if ns.character(at: index) == 10 {
                starts.append(index + 1)
            }
            index += 1
        }
        return starts
    }

    static func line(forUTF16Offset offset: Int, starts: [Int]) -> Int {
        guard !starts.isEmpty else { return 1 }
        let clamped = max(0, offset)
        var low = 0
        var high = starts.count
        while low + 1 < high {
            let mid = (low + high) / 2
            if starts[mid] <= clamped {
                low = mid
            } else {
                high = mid
            }
        }
        return low + 1
    }

    static func utf16Offset(ofLine line: Int, starts: [Int]) -> Int {
        guard !starts.isEmpty else { return 0 }
        let index = min(max(line, 1), starts.count) - 1
        return starts[index]
    }
}

