//
//  FilesFindEngine.swift
//  kero
//
//  全局文件文本搜寻引擎实现，包含 ripgrep CLI 驱动与 Swift 多线程并发 fallback 引擎。
//

import Foundation

/// 全局搜寻引擎类，负责高效检索文件内容及文本替换
public nonisolated final class FilesFindEngine: @unchecked Sendable {
    /// 共享单例引擎实例
    public static let shared = FilesFindEngine()

    private init() {}

    /// 执行搜寻任务，优先使用系统的 ripgrep，若无则使用 Swift 多线程引擎
    /// - Parameters:
    ///   - rootPath: 要搜寻的项目根目录
    ///   - options: 搜寻选项配置
    ///   - onProgress: 发现新文件匹配结果时的增量回调
    /// - Returns: 所有匹配的文件搜索结果数组
    public func search(
        rootPath: String,
        options: SearchOptions,
        onProgress: (@Sendable (FileSearchResult) -> Void)? = nil
    ) async throws -> [FileSearchResult] {
        guard !options.query.isEmpty, FileManager.default.fileExists(atPath: rootPath) else {
            return []
        }

        // 优先尝试查找 ripgrep 二进制
        if let rgPath = findRipgrepExecutable() {
            do {
                return try await searchWithRipgrep(
                    rgPath: rgPath,
                    rootPath: rootPath,
                    options: options,
                    onProgress: onProgress
                )
            } catch {
                try Task.checkCancellation()
                // 如果 rg 搜寻异常，降级至 Swift 原生并发搜寻引擎
                return try await searchWithSwiftFallback(
                    rootPath: rootPath,
                    options: options,
                    onProgress: onProgress
                )
            }
        } else {
            return try await searchWithSwiftFallback(
                rootPath: rootPath,
                options: options,
                onProgress: onProgress
            )
        }
    }

    // MARK: - Ripgrep (rg) 搜索引擎实现

    /// 优先使用 Bundle 内置或 VendorBin 目录下的 ripgrep 二进制，其次探测系统常用路径
    private func findRipgrepExecutable() -> String? {
        var candidates: [String] = []
        let fileManager = FileManager.default

        // 1. Bundle 资源路径 (打包成 App 后)
        if let bundlePath = Bundle.main.path(forResource: "rg", ofType: nil) {
            candidates.append(bundlePath)
        }
        if let vendorBinBundlePath = Bundle.main.path(forResource: "rg", ofType: nil, inDirectory: "VendorBin") {
            candidates.append(vendorBinBundlePath)
        }

        // 2. 源代码/工程相对路径 (开发及测试模式下)
        let currentDir = fileManager.currentDirectoryPath
        candidates.append("\(currentDir)/kero/VendorBin/rg")
        candidates.append("\(currentDir)/VendorBin/rg")

        // 3. 项目 App Resources 相对路径
        if let mainExecutableURL = Bundle.main.executableURL {
            let bundleResourceDir = mainExecutableURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources").path
            candidates.append("\(bundleResourceDir)/VendorBin/rg")
            candidates.append("\(bundleResourceDir)/rg")
        }

        // 4. 系统常用 PATH 路径
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/rg",
            "/usr/local/bin/rg",
            "/usr/bin/rg",
            "/bin/rg"
        ])

        for path in candidates {
            if fileManager.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// 使用 ripgrep --json 执行高速搜寻
    private func searchWithRipgrep(
        rgPath: String,
        rootPath: String,
        options: SearchOptions,
        onProgress: (@Sendable (FileSearchResult) -> Void)?
    ) async throws -> [FileSearchResult] {
        let command = RipgrepCommand()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let results = try Self.readRipgrep(rgPath: rgPath, rootPath: rootPath, options: options,
                                                           command: command, onProgress: onProgress)
                        continuation.resume(returning: results)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            command.cancel()
        }
    }

    private static func readRipgrep(
        rgPath: String, rootPath: String, options: SearchOptions, command: RipgrepCommand,
        onProgress: (@Sendable (FileSearchResult) -> Void)?
    ) throws -> [FileSearchResult] {
        var args = ["--json", options.isCaseSensitive ? "-s" : "-i"]
        if options.isMatchWholeWord { args.append("-w") }
        if !options.isUseRegex { args.append("-F") }
        for glob in options.includePattern.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !glob.isEmpty {
            args += ["-g", glob]
        }
        for glob in options.excludePattern.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !glob.isEmpty {
            args += ["-g", glob.hasPrefix("!") ? glob : "!" + glob]
        }
        args += ["-e", options.query, "--", rootPath]

        let process = Process()
        let pipe = Pipe()
        // Process can close passed FileHandles. Keep this search's descriptors local.
        let null = URL(fileURLWithPath: "/dev/null")
        let input = try FileHandle(forReadingFrom: null)
        defer { try? input.close() }
        let diagnostics = try FileHandle(forWritingTo: null)
        defer { try? diagnostics.close() }
        process.executableURL = URL(fileURLWithPath: rgPath)
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = diagnostics
        process.standardInput = input
        let output = pipe.fileHandleForReading
        defer {
            try? output.close()
            try? pipe.fileHandleForWriting.close()
        }
        try command.run(process)
        defer {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }

        var pending = Data()
        var files: [FileSearchResult] = []
        var indexes: [String: Int] = [:]
        // JSON messages can span multiple reads or contain split UTF-8 sequences.
        while let chunk = try output.read(upToCount: 64 * 1024), !chunk.isEmpty {
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: 10) {
                if let result = decodeMatchRecord(pending[start..<newline], rootPath: rootPath) {
                    if let index = indexes[result.path] {
                        files[index].matches.append(contentsOf: result.matches)
                    } else {
                        indexes[result.path] = files.count
                        files.append(result)
                        onProgress?(result)
                    }
                }
                start = pending.index(after: newline)
            }
            if start > pending.startIndex { pending.removeSubrange(pending.startIndex..<start) }
        }
        process.waitUntilExit()
        guard !command.isCancelled else { throw CancellationError() }
        guard process.terminationStatus == 0 || process.terminationStatus == 1 else {
            throw CocoaError(.executableRuntimeMismatch)
        }
        return files
    }

    private static func decodeMatchRecord(_ data: Data, rootPath: String) -> FileSearchResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["type"] as? String == "match",
              let payload = json["data"] as? [String: Any],
              let path = (payload["path"] as? [String: Any])?["text"] as? String,
              let line = (payload["lines"] as? [String: Any])?["text"] as? String,
              let number = payload["line_number"] as? Int,
              let submatches = payload["submatches"] as? [[String: Any]] else { return nil }

        let bytes = Array(line.utf8)
        let matches: [MatchItem] = submatches.compactMap { match in
            guard let start = match["start"] as? Int, let end = match["end"] as? Int,
                  start >= 0, start <= end, end <= bytes.count else { return nil }
            let prefix = String(decoding: bytes[..<start], as: UTF8.self)
            let text = String(decoding: bytes[start..<end], as: UTF8.self)
            let suffix = String(decoding: bytes[end...], as: UTF8.self).trimmingCharacters(in: .newlines)
            let range = NSRange(location: prefix.utf16.count, length: text.utf16.count)
            return MatchItem(lineNumber: number, column: range.location, lineContent: prefix + text + suffix,
                             matchRange: range, previewPrefix: prefix, matchedText: text, previewSuffix: suffix)
        }
        guard !matches.isEmpty else { return nil }
        let rel = path.hasPrefix(rootPath)
            ? String(path.dropFirst(rootPath.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))) : path
        return FileSearchResult(path: path, fileName: URL(fileURLWithPath: path).lastPathComponent,
                                relativePath: rel, matches: matches)
    }

    // MARK: - Swift 多线程原生并发搜索 fallback

    /// 当没有安装 ripgrep 时调用的 Swift 原生并发目录及文件扫描引擎
    private func searchWithSwiftFallback(
        rootPath: String,
        options: SearchOptions,
        onProgress: (@Sendable (FileSearchResult) -> Void)?
    ) async throws -> [FileSearchResult] {
        let rootURL = URL(fileURLWithPath: rootPath)
        let fileManager = FileManager.default

        // 默认忽略的敏感及临时目录
        let defaultExcludes: Set<String> = [
            ".git", "node_modules", ".DS_Store", "build", "dist", ".build", ".tmp_mit", "DerivedData"
        ]

        let regex: NSRegularExpression?
        if options.isUseRegex {
            var pattern = options.query
            if options.isMatchWholeWord {
                pattern = "\\b\(pattern)\\b"
            }
            let regexOptions: NSRegularExpression.Options = options.isCaseSensitive ? [] : [.caseInsensitive]
            regex = try NSRegularExpression(pattern: pattern, options: regexOptions)
        } else {
            regex = nil
        }

        // 递归遍历文件
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var filesToSearch: [URL] = []
        while let fileURL = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let pathComponents = fileURL.pathComponents
            if pathComponents.contains(where: { defaultExcludes.contains($0) }) {
                continue
            }
            var isRegularFile: AnyObject?
            try? (fileURL as NSURL).getResourceValue(&isRegularFile, forKey: .isRegularFileKey)
            if let isFile = isRegularFile as? Bool, isFile {
                // 检查文件体积，避免试图扫描超大文件（例如 > 20MB）
                var fileSize: AnyObject?
                try? (fileURL as NSURL).getResourceValue(&fileSize, forKey: .fileSizeKey)
                if let size = fileSize as? Int, size > 20 * 1024 * 1024 {
                    continue
                }
                filesToSearch.append(fileURL)
            }
        }

        let totalFiles = filesToSearch
        let searchOptions = options

        return await withTaskGroup(of: FileSearchResult?.self) { group in
            for fileURL in totalFiles {
                group.addTaskUnlessCancelled {
                    return self.scanSingleFile(fileURL: fileURL, rootPath: rootPath, options: searchOptions, regex: regex)
                }
            }

            var results: [FileSearchResult] = []
            for await res in group {
                if let res {
                    results.append(res)
                    onProgress?(res)
                }
            }
            return results
        }
    }

    /// 扫描单个文件并返回匹配结果
    private func scanSingleFile(
        fileURL: URL,
        rootPath: String,
        options: SearchOptions,
        regex: NSRegularExpression?
    ) -> FileSearchResult? {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return nil
        }

        let filePath = fileURL.path
        let fileName = fileURL.lastPathComponent
        let relPath = filePath.hasPrefix(rootPath) ? String(filePath.dropFirst(rootPath.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))) : filePath

        var matches: [MatchItem] = []
        let lines = content.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }

        for (index, line) in lines.enumerated() {
            let lineNumber = index + 1
            let nsLine = line as NSString

            if let regex {
                let nsMatches = regex.matches(in: line, options: [], range: NSRange(location: 0, length: nsLine.length))
                for match in nsMatches {
                    let range = match.range
                    let matchedStr = nsLine.substring(with: range)
                    let prefix = nsLine.substring(to: range.location)
                    let suffix = nsLine.substring(from: range.location + range.length)

                    matches.append(MatchItem(
                        lineNumber: lineNumber,
                        column: range.location,
                        lineContent: line,
                        matchRange: range,
                        previewPrefix: prefix,
                        matchedText: matchedStr,
                        previewSuffix: suffix
                    ))
                }
            } else {
                let query = options.query
                var searchRange = NSRange(location: 0, length: nsLine.length)

                let compareOptions: NSString.CompareOptions = options.isCaseSensitive ? [] : [.caseInsensitive]

                while searchRange.location < nsLine.length {
                    let foundRange = nsLine.range(of: query, options: compareOptions, range: searchRange)
                    if foundRange.location == NSNotFound {
                        break
                    }

                    // 检查全字匹配
                    var isMatch = true
                    if options.isMatchWholeWord {
                        let leftBound = foundRange.location
                        let rightBound = foundRange.location + foundRange.length
                        if leftBound > 0 {
                            if isWordCharacter(in: nsLine, at: leftBound - 1) {
                                isMatch = false
                            }
                        }
                        if rightBound < nsLine.length {
                            if isWordCharacter(in: nsLine, at: rightBound) {
                                isMatch = false
                            }
                        }
                    }

                    if isMatch {
                        let matchedStr = nsLine.substring(with: foundRange)
                        let prefix = nsLine.substring(to: foundRange.location)
                        let suffix = nsLine.substring(from: NSMaxRange(foundRange))

                        matches.append(MatchItem(
                            lineNumber: lineNumber,
                            column: foundRange.location,
                            lineContent: line,
                            matchRange: foundRange,
                            previewPrefix: prefix,
                            matchedText: matchedStr,
                            previewSuffix: suffix
                        ))
                    }

                    searchRange.location = foundRange.location + max(1, foundRange.length)
                    searchRange.length = nsLine.length - searchRange.location
                }
            }
        }

        guard !matches.isEmpty else { return nil }
        return FileSearchResult(
            path: filePath,
            fileName: fileName,
            relativePath: relPath,
            matches: matches
        )
    }

    private func isWordCharacter(in line: NSString, at offset: Int) -> Bool {
        let range = line.rangeOfComposedCharacterSequence(at: offset)
        return line.substring(with: range).unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) || $0 == "_" }
    }

    // MARK: - 文本替换逻辑

    /// 替换指定文件中的单条匹配项
    /// - Parameters:
    ///   - filePath: 文件路径
    ///   - match: 要替换的匹配项
    ///   - replacementText: 替换目标文本
    public func replace(match: MatchItem, in filePath: String, with replacementText: String) throws {
        try apply([match], to: filePath, replacement: replacementText)
    }

    /// Replaces the recorded matches in one file only after validating the original text.
    public func replaceAll(in result: FileSearchResult, with replacementText: String) throws {
        try apply(result.matches, to: result.path, replacement: replacementText)
    }

    private func apply(_ matches: [MatchItem], to path: String, replacement: String) throws {
        guard !matches.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        let original = try String(contentsOf: url, encoding: .utf8) as NSString
        let grouped = Dictionary(grouping: matches, by: \.lineNumber)
        let lastLine = grouped.keys.max() ?? 0
        var edits: [NSRange] = []
        var offset = 0
        var number = 1
        while offset < original.length && number <= lastLine {
            var end = 0
            var contentsEnd = 0
            original.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            if let matches = grouped[number] {
                let line = original.substring(with: NSRange(location: offset, length: contentsEnd - offset))
                for match in matches {
                    let range = match.matchRange
                    guard line.utf16.elementsEqual(match.lineContent.utf16),
                          range.location >= 0, range.length >= 0,
                          range.location <= contentsEnd - offset,
                          range.length <= contentsEnd - offset - range.location else {
                        throw ChangedFileError()
                    }
                    edits.append(NSRange(location: offset + range.location, length: range.length))
                }
            }
            offset = end
            number += 1
        }
        guard edits.count == matches.count else { throw ChangedFileError() }
        let updated = NSMutableString(string: original as String)
        var nextOffset = original.length
        for range in edits.sorted(by: { $0.location > $1.location }) {
            guard NSMaxRange(range) <= nextOffset else { throw ChangedFileError() }
            updated.replaceCharacters(in: range, with: replacement)
            nextOffset = range.location
        }
        try (updated as String).write(to: url, atomically: true, encoding: .utf8)
    }

}

private nonisolated struct ChangedFileError: LocalizedError {
    var errorDescription: String? { L10n.t("The file changed after the search. Search again before replacing.") }
}

/// Serializes process start with cancellation from the search task.
private nonisolated final class RipgrepCommand: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }

    func run(_ process: Process) throws {
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            try process.run()
            self.process = process
        }
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            if let process, process.isRunning { process.terminate() }
        }
    }
}
