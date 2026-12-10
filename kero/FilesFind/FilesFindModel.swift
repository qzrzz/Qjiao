//
//  FilesFindModel.swift
//  kero
//
//  FilesFind 的 ViewModel 状态管理中心，负责搜索防抖、结果状态同步、流式 UI 刷新及替换控制。
//

import Combine
import Foundation

@MainActor
public final class FilesFindModel: ObservableObject {
    /// 搜寻配置参数
    @Published public var options: SearchOptions = SearchOptions()
    /// 是否正在搜寻中
    @Published public var isSearching: Bool = false
    /// 搜寻结果集
    @Published public var results: [FileSearchResult] = []
    /// 替换框是否展开
    @Published public var isReplaceExpanded: Bool = false
    /// 高级过滤条件（Include / Exclude）是否展开
    @Published public var isFilterExpanded: Bool = false
    /// 显示模式 (Tree / List)
    @Published public var displayMode: FilesFindDisplayMode = .tree
    /// 搜寻耗时提示与状态文案
    @Published public var statusMessage: String = ""
    /// 搜索耗时（秒）
    @Published public var searchDuration: Double = 0.0
    /// 请求聚焦 Searcher 主搜索框的信号
    @Published public var focusSearchTrigger: UUID = UUID()

    /// 当前搜索任务引用
    private var currentTask: Task<Void, Never>?
    /// 当前项目路径
    private var currentRootPath: String = ""
    private var requestID = UUID()

    public init() {}

    /// 触发搜索框获得焦点
    public func focusSearchField() {
        focusSearchTrigger = UUID()
    }

    /// 总匹配结果数
    public var totalMatchCount: Int {
        results.reduce(0) { $0 + $1.matches.count }
    }

    /// 涉及的匹配文件总数
    public var totalFileCount: Int {
        results.count
    }

    /// 执行异步搜索
    /// - Parameter rootPath: 项目根目录绝对路径
    public func performSearch(rootPath: String) {
        requestID = UUID()
        let request = requestID
        currentRootPath = rootPath
        currentTask?.cancel()
        currentTask = nil

        guard !rootPath.isEmpty, !options.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            results = []
            isSearching = false
            statusMessage = ""
            return
        }

        isSearching = true
        statusMessage = L10n.t("Searching…")
        results = []

        let startTime = Date()
        let localOptions = options

        currentTask = Task { [weak self] in
            do {
                let searchEngine = FilesFindEngine.shared
                let searchResults = try await searchEngine.search(
                    rootPath: rootPath,
                    options: localOptions,
                    onProgress: { [weak self] newResult in
                        Task { @MainActor [weak self] in
                            guard let self, requestID == request, isSearching else { return }
                            if let index = self.results.firstIndex(where: { $0.path == newResult.path }) {
                                self.results[index] = newResult
                            } else {
                                self.results.append(newResult)
                            }
                        }
                    }
                )

                guard let self, !Task.isCancelled, requestID == request else { return }

                self.results = searchResults
                self.isSearching = false
                self.currentTask = nil
                let elapsed = Date().timeIntervalSince(startTime)
                self.searchDuration = elapsed

                if searchResults.isEmpty {
                    self.statusMessage = L10n.t("No results found.")
                } else {
                    self.statusMessage = L10n.format("%lld matches in %lld files (%.2f s)",
                                                     Int64(totalMatchCount), Int64(totalFileCount), elapsed)
                }
            } catch {
                guard let self, !Task.isCancelled, requestID == request else { return }
                self.isSearching = false
                self.currentTask = nil
                self.statusMessage = L10n.format("Search error: %@", error.localizedDescription)
            }
        }
    }

    /// 取消当前搜索任务
    public func cancelSearch() {
        requestID = UUID()
        currentTask?.cancel()
        currentTask = nil
        isSearching = false
        statusMessage = L10n.t("Search cancelled.")
    }

    /// 清空搜寻输入与结果
    public func clear() {
        cancelSearch()
        options.query = ""
        options.replaceText = ""
        results = []
        statusMessage = ""
    }

    /// 展开或折叠所有文件匹配节点
    /// - Parameter expand: true 为全部展开，false 为全部收起
    public func toggleExpandAll(_ expand: Bool) {
        results = results.map {
            var result = $0
            result.isExpanded = expand
            return result
        }
    }

    /// Restores the current search or refreshes it for a different project root.
    func attach(to rootPath: String) {
        if rootPath != currentRootPath || (!isSearching && results.isEmpty && !options.query.isEmpty) {
            performSearch(rootPath: rootPath)
        }
    }

    /// 展开/折叠指定文件的匹配结果
    /// - Parameter result: 目标文件搜索结果
    public func toggleFileExpand(_ result: FileSearchResult) {
        if let index = results.firstIndex(where: { $0.path == result.path }) {
            results[index].isExpanded.toggle()
        }
    }

    /// 从搜索结果中移除某个匹配项
    /// - Parameters:
    ///   - result: 目标文件搜索结果
    ///   - match: 匹配项
    public func dismissMatch(in result: FileSearchResult, match: MatchItem) {
        guard let fileIdx = results.firstIndex(where: { $0.path == result.path }) else { return }
        results[fileIdx].matches.removeAll(where: { $0.id == match.id })
        if results[fileIdx].matches.isEmpty {
            results.remove(at: fileIdx)
        }
    }

    /// 替换单个匹配项
    /// - Parameters:
    ///   - result: 目标文件搜索结果
    ///   - match: 匹配项
    public func replaceMatch(in result: FileSearchResult, match: MatchItem) {
        guard !isSearching, results.first(where: { $0.path == result.path })?.matches.contains(match) == true else { return }
        do {
            try FilesFindEngine.shared.replace(match: match, in: result.path, with: options.replaceText)
            dismissMatch(in: result, match: match)
            if !currentRootPath.isEmpty {
                // 重新刷新文件搜索
                performSearch(rootPath: currentRootPath)
            }
        } catch {
            statusMessage = L10n.format("Replace failed: %@", error.localizedDescription)
        }
    }

    /// 替换指定文件中的所有匹配项
    /// - Parameter result: 目标文件搜索结果
    public func replaceAllInFile(_ result: FileSearchResult) {
        guard !isSearching, let current = results.first(where: { $0.path == result.path }), current.matches == result.matches else { return }
        do {
            try FilesFindEngine.shared.replaceAll(in: result, with: options.replaceText)
            results.removeAll(where: { $0.path == result.path })
            if !currentRootPath.isEmpty {
                performSearch(rootPath: currentRootPath)
            }
        } catch {
            statusMessage = L10n.format("Replace all failed: %@", error.localizedDescription)
        }
    }

    /// 替换项目中的所有匹配项
    public func replaceAllInProject() {
        guard !isSearching, !results.isEmpty else { return }
        var failures: [FileSearchResult] = []
        var firstError: Error?
        for result in results {
            do { try FilesFindEngine.shared.replaceAll(in: result, with: options.replaceText) }
            catch {
                failures.append(result)
                if firstError == nil { firstError = error }
            }
        }
        if let firstError {
            results = failures
            statusMessage = L10n.format("Replace all failed: %@", firstError.localizedDescription)
            return
        }
        if !currentRootPath.isEmpty {
            performSearch(rootPath: currentRootPath)
        }
    }
}
