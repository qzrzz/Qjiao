import Foundation

// MARK: - 搜索 / 替换 / 跳转模型

/// 搜索输入的解析模式：按 UTF-8 文本字节匹配，或按十六进制字节匹配。
nonisolated enum HexSearchMode: String, CaseIterable, Identifiable, Sendable {
    case text = "TEXT"
    case hex = "HEX"

    var id: String { rawValue }
}

/// 输入与字节版本一起构成搜索身份，供取消和结果过期检查使用。
nonisolated struct HexSearchRequest: Equatable, Sendable {
    let query: String
    let mode: HexSearchMode
    let ignoreCase: Bool
    let revision: UInt64
}

/// 十六进制搜索模式：每个模式字节由高 / 低 nibble 组成，nil 表示该 nibble 通配
/// （`??` 整字节通配，`4?` / `?F` nibble 通配）。文本模式无通配。
nonisolated struct HexSearchPattern: Equatable, Sendable {
    nonisolated struct Byte: Equatable, Sendable {
        var high: UInt8?
        var low: UInt8?

        /// 无通配时的确定字节；含通配返回 nil。
        var value: UInt8? {
            guard let high, let low else { return nil }
            return (high << 4) | low
        }
    }

    let bytes: [Byte]

    /// 解析失败（空输入 / 非法 hex 字符 / 奇数位）时返回 nil。
    static func parse(query: String, mode: HexSearchMode) -> HexSearchPattern? {
        switch mode {
        case .text:
            let bytes = query.utf8.map { Byte(high: $0 >> 4, low: $0 & 0xF) }
            return bytes.isEmpty ? nil : HexSearchPattern(bytes: bytes)
        case .hex:
            var cleaned = query
                .replacingOccurrences(of: "0x", with: " ")
                .replacingOccurrences(of: "0X", with: " ")
            cleaned.removeAll { $0.isWhitespace || $0 == "," || $0 == "_" }
            guard !cleaned.isEmpty else { return nil }

            var pattern: [Byte] = []
            var index = cleaned.startIndex
            while index < cleaned.endIndex {
                let distance = cleaned.distance(from: index, to: cleaned.endIndex)
                let next = cleaned.index(index, offsetBy: min(2, distance))
                let pair = String(cleaned[index..<next])

                if pair.count == 1 {
                    // 奇数长度的最后一个字符：单独 `?` 视为整字节通配，否则非法
                    guard pair == "?" else { return nil }
                    pattern.append(Byte(high: nil, low: nil))
                } else {
                    let chars = Array(pair)
                    let high = nibble(chars[0])
                    let low = nibble(chars[1])
                    guard high != nil || chars[0] == "?",
                          low != nil || chars[1] == "?"
                    else { return nil }
                    pattern.append(Byte(high: high, low: low))
                }
                index = next
            }
            return pattern.isEmpty ? nil : HexSearchPattern(bytes: pattern)
        }
    }

    /// `?` 返回 nil（通配），合法 hex 数字返回其值，非法字符返回哨兵。
    private static func nibble(_ character: Character) -> UInt8? {
        guard character != "?", let value = character.hexDigitValue, value < 16 else {
            return nil
        }
        return UInt8(value)
    }

    /// 在数据中查找全部匹配区间（按位置升序、不重叠）。
    /// `ignoreCase` 仅对文本模式的 ASCII 字母生效（hex 模式天然大小写无关）。
    static func find(pattern: HexSearchPattern, in data: Data, ignoreCase: Bool) -> [Range<Int>] {
        guard !Task.isCancelled, !pattern.bytes.isEmpty, !data.isEmpty else { return [] }
        // 忽略大小写：对 ASCII 字母折叠后搜索（折叠不改变字节数与位置映射）
        let folded: [UInt8]
        if ignoreCase {
            folded = data.map(foldByte)
        } else {
            folded = [UInt8](data)
        }
        let hasWildcard = pattern.bytes.contains { $0.high == nil || $0.low == nil }
        if hasWildcard {
            return naiveSearch(pattern: pattern.bytes, in: folded)
        }
        let concrete = pattern.bytes.map { byte in
            let value = (byte.high! << 4) | byte.low!
            return ignoreCase ? foldByte(value) : value
        }
        return kmpSearch(pattern: concrete, in: folded)
    }

    private static func foldByte(_ byte: UInt8) -> UInt8 {
        (0x41...0x5A).contains(byte) ? byte + 0x20 : byte
    }

    /// 带 nibble 通配的朴素搜索：模式通常很短，最坏 O(n·m) 在后台任务中可接受。
    private static func naiveSearch(pattern: [Byte], in data: [UInt8]) -> [Range<Int>] {
        let count = data.count
        let length = pattern.count
        guard length <= count else { return [] }
        var matches: [Range<Int>] = []
        var start = 0
        while start <= count - length {
            if start & 4095 == 0, Task.isCancelled { return [] }
            var matched = true
            for offset in 0..<length {
                let byte = data[start + offset]
                let expected = pattern[offset]
                if let high = expected.high, byte >> 4 != high {
                    matched = false
                    break
                }
                if let low = expected.low, byte & 0xF != low {
                    matched = false
                    break
                }
            }
            if matched {
                matches.append(start..<(start + length))
                start += length
            } else {
                start += 1
            }
        }
        return matches
    }

    /// KMP：无通配的确定模式，最坏 O(n + m)。
    private static func kmpSearch(pattern: [UInt8], in data: [UInt8]) -> [Range<Int>] {
        guard !pattern.isEmpty, pattern.count <= data.count else { return [] }
        var fail = [Int](repeating: 0, count: pattern.count)
        var k = 0
        for i in 1..<pattern.count {
            while k > 0, pattern[i] != pattern[k] { k = fail[k - 1] }
            if pattern[i] == pattern[k] { k += 1 }
            fail[i] = k
        }
        var matches: [Range<Int>] = []
        var j = 0
        for i in 0..<data.count {
            if i & 4095 == 0, Task.isCancelled { return [] }
            while j > 0, data[i] != pattern[j] { j = fail[j - 1] }
            if data[i] == pattern[j] { j += 1 }
            if j == pattern.count {
                matches.append((i - pattern.count + 1)..<(i + 1))
                j = fail[j - 1]
            }
        }
        return matches
    }
}

/// 工具条 → 编辑器视图的命令：跳转偏移、展示并选中匹配。
nonisolated enum HexEditorCommand: Sendable {
    case jump(to: Int)
    case showMatch(index: Int)
}
