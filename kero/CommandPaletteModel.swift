import AppKit
import Combine
import FuzzyMatch

/// 将命令面板条目分为内置命令、项目文件与已打开会话。
enum PaletteSection: Hashable {
    case command
    case file
    case session

    var title: String {
        switch self {
        case .command: return L10n.t("Commands")
        case .file: return L10n.t("Files")
        case .session: return L10n.t("Sessions")
        }
    }
}

/// 命令面板中的单个可选条目，可执行命令、打开文件或跳转终端会话。
struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    /// 标题后的辅助文字，用于展示文件相对目录或会话工作目录。
    var subtitle: String? = nil
    var shortcut: String? = nil
    var section: PaletteSection = .command
    /// 模糊匹配使用的完整文本；默认回退标题。
    var searchText: String? = nil
    let action: () -> Void
}


@MainActor
final class CommandPaletteModel {
    private struct ScoredProjectFile {
        let file: ProjectFile
        let score: Double
    }

    struct ProjectFile: Sendable {
        let name: String
        let relativePath: String
        let absolutePath: String

        var parentPath: String? {
            let parent = (relativePath as NSString).deletingLastPathComponent
            return parent.isEmpty ? nil : parent
        }
    }

    /// Smith-Waterman 排序兼顾单词边界与连续匹配，适合大项目逐键筛选。
    private static let fuzzyMatcher = FuzzyMatcher(config: .smithWaterman)
    private static let maxFileResults = 50
    /// 非 Git 目录回退扫描时跳过的构建产物与依赖目录。
    private nonisolated static let excludedDirectoryNames: Set<String> = [
        ".git", "node_modules", "build", "dist", ".build", ".tmp_mit", "DerivedData",
    ]

    private let commandProvider: () -> [PaletteCommand]
    private let sessionProvider: () -> [PaletteCommand]
    private let rootProvider: () -> String?
    private let openFile: (String) -> Void
    private(set) var query = ""
    private var projectFiles: [ProjectFile] = []
    private(set) var items: [PaletteCommand] = []
    private var highlightQuery: FuzzyQuery?
    private var indexRoot: String?
    private var indexTask: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()
    private var pendingRefresh = false
    private var stopped = false
    var onChange: ((_ resetsSelection: Bool) -> Void)?

    init(commands: @escaping () -> [PaletteCommand], sessions: @escaping () -> [PaletteCommand], root: @escaping () -> String?, openFile: @escaping (String) -> Void) {
        commandProvider = commands
        sessionProvider = sessions
        rootProvider = root
        self.openFile = openFile
        refresh()
    }
    deinit { indexTask?.cancel() }

    func observe(_ publisher: AnyPublisher<Void, Never>) {
        publisher.sink { [weak self] in
            guard let self, !self.pendingRefresh else { return }
            self.pendingRefresh = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingRefresh = false
                self.refresh()
            }
        }.store(in: &subscriptions)
    }

    func setQuery(_ value: String) {
        guard value != query else { return }
        query = value
        refresh(resetsSelection: true)
    }

    func refresh(resetsSelection: Bool = false) {
        guard !stopped else { return }
        updateFileIndex()
        let pattern = query.trimmingCharacters(in: .whitespaces)
        highlightQuery = pattern.isEmpty ? nil : Self.fuzzyMatcher.prepare(pattern)
        items = filtered
        onChange?(resetsSelection)
    }

    func stop() {
        stopped = true
        indexTask?.cancel()
        indexTask = nil
        subscriptions.removeAll()
    }

    private func updateFileIndex() {
        let root = query.trimmingCharacters(in: .whitespaces).isEmpty ? nil : rootProvider()
        guard root != indexRoot else { return }
        indexTask?.cancel()
        indexRoot = root
        projectFiles = []
        guard let root else { return }
        indexTask = Task { [weak self] in
            let indexing = Task.detached(priority: .userInitiated) { Self.loadProjectFiles(in: root) }
            let files = await withTaskCancellationHandler { await indexing.value } onCancel: { indexing.cancel() }
            guard !Task.isCancelled, let self, self.indexRoot == root else { return }
            self.projectFiles = files
            self.items = self.filtered
            self.onChange?(false)
        }
    }

    /// 只为复用表格当前请求的行生成高亮，统一使用 AppKit 字体与颜色。
    func attributedTitle(_ command: PaletteCommand, isSelected: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString(string: command.title, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: isSelected ? NSColor.labelColor : NSColor.secondaryLabelColor,
        ])
        if command.section == .file, let highlightQuery {
            for range in filenameMatchRanges(for: command, query: highlightQuery) {
                result.addAttributes([
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold),
                    .foregroundColor: Theme.cursor,
                ], range: NSRange(range, in: command.title))
            }
        }
        return result
    }

    private var filtered: [PaletteCommand] {
        let pattern = query.trimmingCharacters(in: .whitespaces)
        guard !pattern.isEmpty else { return commandProvider() + sessionProvider() }

        let fuzzyQuery = Self.fuzzyMatcher.prepare(pattern)
        var buffer = Self.fuzzyMatcher.makeBuffer()
        var items = matching(commandProvider(), fuzzyQuery, buffer: &buffer)
        items.append(contentsOf: matchingFiles(fuzzyQuery, buffer: &buffer))
        items.append(contentsOf: matching(sessionProvider(), fuzzyQuery, buffer: &buffer))
        return items
    }

    /// 在单个分组内按匹配分数排序，分组本身仍维持命令、文件、会话的固定顺序。
    private func matching(
        _ commands: [PaletteCommand],
        _ query: FuzzyQuery,
        buffer: inout ScoringBuffer
    ) -> [PaletteCommand] {
        var matches: [(command: PaletteCommand, score: Double, order: Int)] = []
        matches.reserveCapacity(commands.count)
        for (order, command) in commands.enumerated() {
            guard let score = fuzzyScore(
                command.searchText ?? command.title,
                query,
                buffer: &buffer
            ) else { continue }
            matches.append((command, score, order))
        }
        matches.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.order < $1.order
        }
        return matches.map(\.command)
    }

    /// 扫描全部索引文件，但只为匹配最强的前 50 项创建界面条目。
    private func matchingFiles(
        _ query: FuzzyQuery,
        buffer: inout ScoringBuffer
    ) -> [PaletteCommand] {
        var best: [ScoredProjectFile] = []
        best.reserveCapacity(Self.maxFileResults)
        for file in projectFiles {
            guard let score = fileScore(file, query, buffer: &buffer) else {
                continue
            }
            let match = ScoredProjectFile(file: file, score: score)
            if best.count == Self.maxFileResults,
               let weakest = best.last,
               !ranksBefore(match, weakest) {
                continue
            }

            let index = insertionIndex(for: match, in: best)
            best.insert(match, at: index)
            if best.count > Self.maxFileResults {
                best.removeLast()
            }
        }
        // 条目只捕获打开文件的回调，避免 items → action → model 形成保留环。
        let openFile = self.openFile
        return best.map { match in
            let file = match.file
            return PaletteCommand(
                id: "file-\(file.absolutePath)",
                title: file.name,
                systemImage: "doc",
                subtitle: file.parentPath,
                section: .file,
                searchText: file.relativePath
            ) {
                openFile(file.absolutePath)
            }
        }
    }

    /// 文件名直接匹配总是优先于仅命中父目录的结果。
    private func fileScore(
        _ file: ProjectFile,
        _ query: FuzzyQuery,
        buffer: inout ScoringBuffer
    ) -> Double? {
        if let basenameScore = fuzzyScore(file.name, query, buffer: &buffer) {
            return 1 + basenameScore
        }
        return fuzzyScore(file.relativePath, query, buffer: &buffer)
    }

    private func insertionIndex(
        for match: ScoredProjectFile,
        in matches: [ScoredProjectFile]
    ) -> Int {
        var lowerBound = 0
        var upperBound = matches.count
        while lowerBound < upperBound {
            let middle = (lowerBound + upperBound) / 2
            if ranksBefore(match, matches[middle]) {
                upperBound = middle
            } else {
                lowerBound = middle + 1
            }
        }
        return lowerBound
    }

    private func ranksBefore(
        _ lhs: ScoredProjectFile,
        _ rhs: ScoredProjectFile
    ) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        return lhs.file.relativePath.localizedStandardCompare(rhs.file.relativePath)
            == .orderedAscending
    }

    /// 使用预处理查询和复用缓冲区，避免为索引中的每个文件重复分配临时对象。
    @inline(__always)
    private func fuzzyScore(
        _ candidate: String,
        _ query: FuzzyQuery,
        buffer: inout ScoringBuffer
    ) -> Double? {
        var candidate = candidate
        return candidate.withUTF8 { bytes in
            Self.fuzzyMatcher.score(
                utf8: bytes,
                against: query,
                buffer: &buffer
            )?.score
        }
    }

    /// 为项目文件名生成模糊匹配高亮范围。
    private func filenameMatchRanges(
        for command: PaletteCommand,
        query: FuzzyQuery
    ) -> [Range<String.Index>] {
        if let ranges = Self.fuzzyMatcher.highlight(command.title, against: query) {
            return ranges
        }
        guard let relativePath = command.searchText,
              relativePath.hasSuffix(command.title),
              let pathRanges = Self.fuzzyMatcher.highlight(relativePath, against: query)
        else { return [] }

        let filenameStart = relativePath.index(
            relativePath.endIndex,
            offsetBy: -command.title.count
        )
        return pathRanges.compactMap { pathRange in
            guard pathRange.upperBound > filenameStart else { return nil }
            let clippedLower = max(pathRange.lowerBound, filenameStart)
            let lowerOffset = relativePath.distance(from: filenameStart, to: clippedLower)
            let upperOffset = relativePath.distance(from: filenameStart, to: pathRange.upperBound)
            guard let lower = command.title.index(
                command.title.startIndex,
                offsetBy: lowerOffset,
                limitedBy: command.title.endIndex
            ),
            let upper = command.title.index(
                command.title.startIndex,
                offsetBy: upperOffset,
                limitedBy: command.title.endIndex
            ) else { return nil }
            return lower..<upper
        }
    }

    // MARK: - Project file index

    /// Git 仓库优先使用 ignore-aware 索引，普通目录回退为过滤后的原生遍历。
    nonisolated static func loadProjectFiles(in root: String) -> [ProjectFile] {
        if let paths = gitProjectFilePaths(in: root) {
            return projectFiles(for: paths, in: root)
        }
        return enumeratedProjectFiles(in: root)
    }

    private nonisolated static func gitProjectFilePaths(in root: String) -> Set<String>? {
        var tracked = GitStatusModel.runGit(
            ["ls-files", "--cached", "--recurse-submodules", "-z"],
            in: root
        )
        // 子模块缺失或损坏时仍应允许搜索仓库中的其他文件。
        if tracked.status != 0 {
            tracked = GitStatusModel.runGit(["ls-files", "--cached", "-z"], in: root)
        }
        let untracked = GitStatusModel.runGit(
            ["ls-files", "--others", "--exclude-standard", "-z"],
            in: root
        )
        guard tracked.status == 0, untracked.status == 0 else { return nil }
        return Set(nulSeparatedPaths(tracked.stdout) + nulSeparatedPaths(untracked.stdout))
    }

    private nonisolated static func nulSeparatedPaths(_ output: String) -> [String] {
        output.split(separator: "\0").map(String.init)
    }

    private nonisolated static func projectFiles(
        for relativePaths: Set<String>,
        in root: String
    ) -> [ProjectFile] {
        let fileManager = FileManager.default
        return relativePaths.compactMap { relativePath in
            guard !Task.isCancelled else { return nil }
            let absolutePath = (root as NSString).appendingPathComponent(relativePath)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: absolutePath, isDirectory: &isDirectory),
                  !isDirectory.boolValue
            else { return nil }
            return ProjectFile(
                name: (relativePath as NSString).lastPathComponent,
                relativePath: relativePath,
                absolutePath: absolutePath
            )
        }
        .sorted {
            $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
    }

    private nonisolated static func enumeratedProjectFiles(in root: String) -> [ProjectFile] {
        let rootURL = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey]
        let keySet = Set(keys)
        let rootPrefix = rootURL.path == "/" ? "/" : rootURL.path + "/"
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return [] }

        var files: [ProjectFile] = []
        while let url = enumerator.nextObject() as? URL {
            if Task.isCancelled { break }
            if Self.excludedDirectoryNames.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: keySet) else {
                continue
            }
            if values.isDirectory == true {
                continue
            }
            guard values.isRegularFile == true,
                  url.path.hasPrefix(rootPrefix)
            else { continue }

            let relativePath = String(url.path.dropFirst(rootPrefix.count))
            files.append(
                ProjectFile(
                    name: url.lastPathComponent,
                    relativePath: relativePath,
                    absolutePath: url.path
                )
            )
        }
        return files.sorted {
            $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
    }

}
