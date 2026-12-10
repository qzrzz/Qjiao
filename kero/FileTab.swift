import AppKit
import Combine
import Darwin
import UniformTypeIdentifiers

/// A file opened as a tab in a project. Text content lives here (not in the
/// view) so edits survive tab switches.
@MainActor
final class FileTab: nonisolated ObservableObject, nonisolated Identifiable {
    nonisolated let id = UUID()
    /// Mutable so a rename in the file tree can re-point the tab without
    /// tearing it down (the id — hence the editor and its state — is stable).
    @Published private(set) var path: String

    enum Content {
        case text
        case image(NSImage)
        case hex
        case unavailable(String)
    }

    @Published private(set) var content: Content
    /// Current editor text, written back by the editor on every edit. Not
    /// published: the editor owns display, this is only read back for saves.
    var text: String
    /// The content as last loaded from or saved to disk. `isDirty` is the
    /// difference between this and `text`, so undoing edits back to it (or
    /// retyping the same characters) clears the dirty indicator rather than
    /// leaving it stuck on.
    private var savedText = ""
    /// 十六进制编辑模式下的工作字节。Not published：HexEditorNSView 拥有显示。
    private(set) var hexDataRevision: UInt64 = 0
    /// 字节编辑只通知原生消费者，不让文件外层 SwiftUI 随每个字节重算。
    let hexDataDidChange = PassthroughSubject<Void, Never>()
    var hexData = Data() {
        didSet {
            hexDataRevision &+= 1
            invalidateHexSearchResults(clearError: false)
            hexDataDidChange.send()
        }
    }
    private var hexSearchOperation: Task<[Range<Int>], Never>?
    private var runningHexSearchRequest: HexSearchRequest?
    var hexSearchRequest: HexSearchRequest {
        .init(query: hexFindQuery, mode: hexFindMode, ignoreCase: hexFindIgnoreCase, revision: hexDataRevision)
    }
    /// 十六进制编辑模式下最后一次写入磁盘的字节，`isDirty` 即两者之差。
    private var savedHexData = Data()
    /// 十六进制编辑器的光标偏移 / 选区摘要，供底部状态栏展示。
    @Published private(set) var hexSelectionSummary: String?
    /// 十六进制编辑器撤销栈：随 FileTab 生命周期（工具条替换与编辑器键入共用，
    /// 跨挂载保留；目标始终是 FileTab 自身，无悬垂记录）。
    let hexUndoManager: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }()
    /// 工具条 → 编辑器视图的命令回调（跳转 / 展示匹配）。
    var onHexEditorCommand: ((HexEditorCommand) -> Void)?
    /// Find 菜单 → 十六进制工具条的回调（⌘F / ⌘G / ⌘E 路由）。
    var onHexFindAction: ((FindAction) -> Void)?
    weak var hexFindOwner: AnyObject?
    weak var hexEditorOwner: AnyObject?

    // MARK: 搜索 / 替换 / 跳转状态

    /// 查找输入（文本或十六进制）。
    @Published var hexFindQuery = "" {
        didSet { if oldValue != hexFindQuery { invalidateHexSearchResults() } }
    }
    /// 查找输入模式。
    @Published var hexFindMode: HexSearchMode = .text {
        didSet { if oldValue != hexFindMode { invalidateHexSearchResults() } }
    }
    /// 文本查找是否区分大小写（hex 模式天然大小写无关）。
    @Published var hexFindIgnoreCase = false {
        didSet { if oldValue != hexFindIgnoreCase { invalidateHexSearchResults() } }
    }
    /// 替换输入（文本或十六进制）。
    @Published var hexReplaceQuery = ""
    /// 替换输入模式。
    @Published var hexReplaceMode: HexSearchMode = .text
    /// 全部匹配区间（按位置升序），由后台搜索任务写回。
    @Published var hexMatches: [Range<Int>] = []
    /// 当前匹配在 `hexMatches` 中的下标。
    @Published var hexCurrentMatchIndex = 0
    /// 搜索输入解析失败时的提示。
    @Published var hexSearchError: String?
    /// 跳转输入（十进制或 0x 十六进制）。
    @Published var hexJumpQuery = ""
    /// 跳转模式（0 = 十进制，1 = 十六进制）。
    @Published var hexJumpMode = 0
    /// Scroll position and cursor, written back by the editor as they
    /// change. Lives here (not in the view) so the state survives tab
    /// switches, and in the session snapshot so it survives relaunches. Not
    /// published for the same reason as `text`.
    var editorState = EditorState()

    @Published private(set) var isDirty = false
    @Published var saveError: String?
    /// 当前选择的行数与字符数，供底部状态栏展示。
    @Published private(set) var selectionSummary: String?
    /// 文本变更代数。`text` 本身不发布，预览等旁路视图靠这个感知编辑。
    @Published private(set) var textRevision: UInt64 = 0

    /// 当文件在外部被修改且本地有未保存内容时为 true，触发冲突提示条。
    @Published var hasExternalConflict = false

    /// 磁盘文件最后一次修改时间
    private var lastDiskModificationDate: Date?
    /// 图片内容指纹；用于识别修改时间精度不足或原子替换造成的外部更新。
    private var imageFingerprint: Int?
    /// 内部写操作标志，防止内部保存触发外部修改检测
    private var isInternalSaving = false

    /// 监听当前文件和所在目录变动的 DispatchSource 实例列表
    private nonisolated(unsafe) var watcherSources: [DispatchSourceFileSystemObject] = []
    private nonisolated(unsafe) var watchDebounceWorkItem: DispatchWorkItem?
    /// `afterDelay` 自动保存的待执行任务。
    private nonisolated(unsafe) var autoSaveWorkItem: DispatchWorkItem?
    private var activeCancellables = Set<AnyCancellable>()

    /// The editor's scroll view while this file is on screen, so a pane-move
    /// drag can snapshot it for the drag thumbnail. Weak — owned by the mounted
    /// editor, nils out when the pane unmounts.
    weak var editorView: NSView?
    /// 当前挂载编辑器的文本同步回调；使用弱引用捕获，避免文件与协调器互相持有。
    var onReloadEditorText: (() -> Void)?
    /// 当前文本宿主独占回调与选区写回，避免旧 pane 的晚到事件污染新宿主。
    weak var textEditorOwner: AnyObject?
    /// 当前挂载十六进制编辑器的数据同步回调（外部变动静默重载后调用）。
    var onReloadHexData: (() -> Void)?
    /// 当外部触发精确定位（如从搜索结果点击跳转）时的回调
    var onJumpToSelection: ((NSRange) -> Void)?
    /// Markdown 预览：把编辑器当前可见的源码行（1-based，可含小数）同步到预览。
    weak var markdownEditorOwner: AnyObject?
    weak var markdownPreviewOwner: AnyObject?
    var onMarkdownScrollToPreview: ((Double) -> Void)?
    /// Markdown 预览：把预览当前可见块对应的源码行同步回编辑器。
    var onMarkdownScrollToEditor: ((Double) -> Void)?
    /// 预览刚打开或 HTML 重渲后，请编辑器再发一次当前可见行。
    var emitMarkdownEditorVisibleLine: (() -> Void)?
    /// 程序化滚动后的回声抑制截止时间（`systemUptime`）。
    private var markdownScrollEchoUntil: TimeInterval = 0

    func beginMarkdownScrollEchoSuppression(for duration: TimeInterval = 0.32) {
        markdownScrollEchoUntil = ProcessInfo.processInfo.systemUptime + duration
    }

    var isMarkdownScrollEchoSuppressed: Bool {
        ProcessInfo.processInfo.systemUptime < markdownScrollEchoUntil
    }

    private static let maxTextBytes = 5 << 20
    /// 十六进制编辑器可打开的最大字节数（64 MiB），超过则提示无法打开。
    static let maxHexBytes = 64 << 20
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "webp", "jxl", "tiff", "bmp", "icns",
    ]

    /// - Parameter hexEditor: 以十六进制编辑器模式打开（显式指定，如右键菜单）。
    ///   为 false 时按内容自动选择：图片 → 预览；UTF-8 文本（≤ 5 MiB）→ 文本编辑器；
    ///   其余二进制文件 / 超大文本文件（≤ 64 MiB）→ 十六进制编辑器。
    init(path: String, hexEditor: Bool = false) {
        self.path = path
        let url = URL(fileURLWithPath: path)
        if !hexEditor,
           Self.imageExtensions.contains(url.pathExtension.lowercased()),
           let data = try? Data(contentsOf: url),
           let image = NSImage(data: data) {
            content = .image(image)
            text = ""
            imageFingerprint = data.hashValue
            lastDiskModificationDate = currentDiskModificationDate()
            startFileWatcher()
            setupAppFocusObservation()
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            content = .unavailable("Could not read file")
            text = ""
            return
        }
        let isText = data.count <= Self.maxTextBytes
            && String(data: data, encoding: .utf8) != nil
        if !hexEditor, isText {
            let string = String(data: data, encoding: .utf8) ?? ""
            content = .text
            text = string
            savedText = string
            lastDiskModificationDate = currentDiskModificationDate()
            startFileWatcher()
            setupAppFocusObservation()
            SyntaxHighlighting.precompile(for: path)
            return
        }
        guard data.count <= Self.maxHexBytes else {
            content = .unavailable(
                isText ? "File is too large to open" : "Binary file"
            )
            text = ""
            return
        }
        content = .hex
        text = ""
        hexData = data
        savedHexData = data
        lastDiskModificationDate = currentDiskModificationDate()
        startFileWatcher()
        setupAppFocusObservation()
    }

    deinit {
        stopFileWatcher()
    }

    var name: String {
        (path as NSString).lastPathComponent
    }

    /// Re-points this tab at a new location after the file (or a directory
    /// above it) was renamed on disk. The bytes are unchanged, so nothing
    /// reloads; subsequent saves write to the new path.
    func updatePath(_ newPath: String) {
        guard newPath != path else { return }
        path = newPath
        lastDiskModificationDate = currentDiskModificationDate()
        startFileWatcher()
    }

    /// Recompute `isDirty` from the current `text` against the saved
    /// baseline. Called after every editor change (including undo/redo), so
    /// reverting to the saved content clears the dirty state.
    func refreshDirtyState() {
        let dirty: Bool
        switch content {
        case .text:
            dirty = text != savedText
        case .hex:
            dirty = hexData != savedHexData
        default:
            dirty = false
        }
        if isDirty != dirty {
            isDirty = dirty
        }
        if isDirty {
            scheduleAutoSaveIfNeeded()
        } else {
            cancelAutoSave()
        }
    }

    func save() {
        cancelAutoSave()
        guard isDirty else { return }
        switch content {
        case .text:
            isInternalSaving = true
            defer { isInternalSaving = false }
            do {
                try text.write(toFile: path, atomically: true, encoding: .utf8)
                savedText = text
                isDirty = false
                hasExternalConflict = false
                saveError = nil
                lastDiskModificationDate = currentDiskModificationDate()
            } catch {
                saveError = error.localizedDescription
            }
        case .hex:
            isInternalSaving = true
            defer { isInternalSaving = false }
            do {
                try hexData.write(to: URL(fileURLWithPath: path), options: .atomic)
                savedHexData = hexData
                isDirty = false
                hasExternalConflict = false
                saveError = nil
                lastDiskModificationDate = currentDiskModificationDate()
            } catch {
                saveError = error.localizedDescription
            }
        default:
            break
        }
    }

    // MARK: - 十六进制编辑

    var isHexMode: Bool {
        if case .hex = content { return true }
        return false
    }

    /// 单字节的 ASCII 展示字符：可打印字符原样显示，其余用 `.` 占位。
    /// 供十六进制编辑器与 Tab Switcher 预览共用。
    static func asciiPreviewCharacter(for byte: UInt8) -> String {
        (0x20...0x7E).contains(byte) ? String(UnicodeScalar(byte)) : "."
    }

    /// 修改单个字节并登记撤销（`undoManager` 为 nil 时仅修改，用于撤销回放）。
    func setHexByte(at offset: Int, to value: UInt8, undoManager: UndoManager? = nil) {
        guard offset >= 0, offset < hexData.count else { return }
        let old = hexData[offset]
        guard old != value else { return }
        let opensGroup = undoManager?.groupingLevel == 0
        if opensGroup { undoManager?.beginUndoGrouping() }
        defer { if opensGroup { undoManager?.endUndoGrouping() } }
        undoManager?.registerUndo(withTarget: self) { file in
            file.setHexByte(at: offset, to: old, undoManager: undoManager)
        }
        hexData[offset] = value
        refreshDirtyState()
    }

    /// 以 `data` 覆盖 `[offset, offset+count)` 区间（越界部分截断，不改变文件长度），
    /// 并登记撤销。粘贴与剪切共用此入口。
    func replaceHexBytes(
        at offset: Int, with data: Data, undoManager: UndoManager? = nil
    ) {
        guard !data.isEmpty, offset >= 0, offset < hexData.count else { return }
        let count = min(data.count, hexData.count - offset)
        guard count > 0 else { return }
        let range = offset..<(offset + count)
        let old = hexData.subdata(in: range)
        guard old != data.prefix(count) else { return }
        let opensGroup = undoManager?.groupingLevel == 0
        if opensGroup { undoManager?.beginUndoGrouping() }
        defer { if opensGroup { undoManager?.endUndoGrouping() } }
        undoManager?.registerUndo(withTarget: self) { file in
            file.replaceHexBytes(at: offset, with: old, undoManager: undoManager)
        }
        hexData.replaceSubrange(range, with: data.prefix(count))
        refreshDirtyState()
    }

    /// 十六进制编辑器光标 / 选区变化时写回 editorState（字节偏移语义）与状态栏摘要。
    func updateHexSelection(offset: Int, length: Int) {
        editorState.selectionLocation = offset
        editorState.selectionLength = length
        let summary = String(format: "0x%08X", offset) + (length > 0 ? " · " + L10n.format("%d bytes", length) : "")
        if hexSelectionSummary != summary { hexSelectionSummary = summary }
    }

    /// 以 `data` 替换 `[lowerBound, upperBound)` 区间；支持任意长度变化
    /// （替换为更长 / 更短的字节序列、空替换即删除）。
    func replaceHexRange(
        _ range: Range<Int>, with data: Data, undoManager: UndoManager? = nil
    ) {
        guard range.lowerBound >= 0, range.upperBound <= hexData.count else { return }
        let old = hexData.subdata(in: range)
        guard old != data else { return }
        let opensGroup = undoManager?.groupingLevel == 0
        if opensGroup { undoManager?.beginUndoGrouping() }
        defer { if opensGroup { undoManager?.endUndoGrouping() } }
        // 长度变化后，逆操作覆盖的是新写入区间，不是原匹配区间。
        let inverseRange = range.lowerBound..<(range.lowerBound + data.count)
        undoManager?.registerUndo(withTarget: self) { file in
            file.replaceHexRange(inverseRange, with: old, undoManager: undoManager)
        }
        hexData.replaceSubrange(range, with: data)
        refreshDirtyState()
        // 工具条替换可能不改变 dirty 状态，主动通知视图重建几何并重绘。
        objectWillChange.send()
    }

    // MARK: - 十六进制搜索 / 替换 / 跳转

    /// 当前匹配区间；无匹配或索引越界时为 nil。
    var currentHexMatchRange: Range<Int>? {
        hexMatches.indices.contains(hexCurrentMatchIndex)
            ? hexMatches[hexCurrentMatchIndex] : nil
    }

    /// 输入或数据变化后立即禁用旧匹配的替换入口，不等待下一轮异步搜索。
    private func invalidateHexSearchResults(clearError: Bool = true) {
        hexSearchOperation?.cancel()
        hexSearchOperation = nil
        runningHexSearchRequest = nil
        if !hexMatches.isEmpty { hexMatches = [] }
        if hexCurrentMatchIndex != 0 { hexCurrentMatchIndex = 0 }
        if clearError && hexSearchError != nil { hexSearchError = nil }
    }

    /// 查询或模式变化后由工具条触发：后台计算全部匹配并写回。
    /// 旧任务的结果若已过期（用户继续输入）会被丢弃。
    func performHexSearchAsync() async {
        guard !Task.isCancelled else { return }
        let request = hexSearchRequest
        guard !request.query.isEmpty else {
            hexSearchOperation?.cancel()
            runningHexSearchRequest = nil
            hexSearchOperation = nil
            if !hexMatches.isEmpty { hexMatches = [] }
            if hexCurrentMatchIndex != 0 { hexCurrentMatchIndex = 0 }
            if hexSearchError != nil { hexSearchError = nil }
            return
        }
        guard let pattern = HexSearchPattern.parse(query: request.query, mode: request.mode) else {
            hexSearchOperation?.cancel()
            runningHexSearchRequest = nil
            hexSearchOperation = nil
            if !hexMatches.isEmpty { hexMatches = [] }
            if hexCurrentMatchIndex != 0 { hexCurrentMatchIndex = 0 }
            let error = L10n.t("Invalid hex pattern")
            if hexSearchError != error { hexSearchError = error }
            return
        }
        let operation: Task<[Range<Int>], Never>
        if runningHexSearchRequest == request, let existing = hexSearchOperation, !existing.isCancelled {
            operation = existing
        } else {
            hexSearchOperation?.cancel()
            let data = hexData
            operation = Task.detached(priority: .userInitiated) {
                HexSearchPattern.find(pattern: pattern, in: data, ignoreCase: request.mode == .text && request.ignoreCase)
            }
            runningHexSearchRequest = request
            hexSearchOperation = operation
        }
        let matches = await operation.value
        // 大小写和字节版本也必须吻合；旧数据的匹配不能覆盖新编辑结果。
        guard !Task.isCancelled, !operation.isCancelled, request == hexSearchRequest else { return }
        if hexMatches != matches { hexMatches = matches }
        if hexSearchError != nil { hexSearchError = nil }
        let next = matches.isEmpty ? 0 : min(hexCurrentMatchIndex, matches.count - 1)
        if hexCurrentMatchIndex != next { hexCurrentMatchIndex = next }
    }

    /// 仅当前挂载者停止共享搜索，旧视图退出不能取消新视图正在等的同一请求。
    func cancelHexSearch() {
        hexSearchOperation?.cancel()
        hexSearchOperation = nil
        runningHexSearchRequest = nil
    }

    /// 移动到下一个 / 上一个匹配（循环）并让编辑器展示。
    func hexShowNextMatch(delta: Int) {
        guard !hexMatches.isEmpty else { return }
        let count = hexMatches.count
        hexCurrentMatchIndex = ((hexCurrentMatchIndex + delta) % count + count) % count
        onHexEditorCommand?(.showMatch(index: hexCurrentMatchIndex))
    }

    /// 替换当前匹配；替换后旧匹配失效并重新搜索。
    func hexReplaceCurrentMatch() {
        guard let range = currentHexMatchRange,
              let pattern = HexSearchPattern.parse(
                  query: hexReplaceQuery, mode: hexReplaceMode
              )
        else { NSSound.beep(); return }
        // 替换内容不允许通配；text 模式恒为确定字节
        let values = pattern.bytes.compactMap(\.value)
        guard values.count == pattern.bytes.count, !values.isEmpty else {
            NSSound.beep()
            return
        }
        replaceHexRange(range, with: Data(values), undoManager: hexUndoManager)
        hexMatches = []
        hexCurrentMatchIndex = 0
        Task { await performHexSearchAsync() }
    }

    /// 从后往前替换全部匹配（一次撤销分组），确认后执行并重新搜索。
    func hexReplaceAllMatches() {
        guard !hexMatches.isEmpty,
              let pattern = HexSearchPattern.parse(
                  query: hexReplaceQuery, mode: hexReplaceMode
              )
        else { NSSound.beep(); return }
        let values = pattern.bytes.compactMap(\.value)
        guard values.count == pattern.bytes.count, !values.isEmpty else {
            NSSound.beep()
            return
        }
        let count = hexMatches.count
        let request = hexSearchRequest
        let alert = NSAlert()
        alert.messageText = L10n.format("Replace %d matches?", count)
        alert.informativeText = L10n.t("This can be undone with Undo.")
        alert.addButton(withTitle: L10n.t("Replace All"))
        alert.addButton(withTitle: L10n.t("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard applyConfirmedHexReplaceAll(replacement: Data(values), request: request) else {
            hexSearchError = L10n.t("File changed while confirming replacement. Search again.")
            return
        }
    }

    /// 确认后再核对字节版本；替换和一次撤销由模型完成，不依赖工具条是否挂载。
    @discardableResult
    func applyConfirmedHexReplaceAll(replacement: Data, request: HexSearchRequest) -> Bool {
        guard !replacement.isEmpty, !hexMatches.isEmpty, request == hexSearchRequest else { return false }
        let ranges = hexMatches
        guard ranges.allSatisfy({ $0.lowerBound >= 0 && $0.upperBound <= hexData.count }) else { return false }
        hexUndoManager.beginUndoGrouping()
        for range in ranges.reversed() { replaceHexRange(range, with: replacement, undoManager: hexUndoManager) }
        hexUndoManager.endUndoGrouping()
        hexMatches = []
        hexCurrentMatchIndex = 0
        Task { await performHexSearchAsync() }
        return true
    }

    /// 「跳转到偏移」对话框中十六进制单选/复选框 (`NSButton` checkbox) 的事件响应 Target。
    private final class HexJumpCheckboxTarget: NSObject {
        var onStateChanged: ((Bool) -> Void)?

        @objc func checkboxClicked(_ sender: NSButton) {
            onStateChanged?(sender.state == .on)
        }
    }

    /// 弹出「跳转到偏移」对话框：输入框 + 1 个「十六进制」单选框，
    /// 默认十进制，勾选为十六进制，确认后让编辑器滚动到目标字节。输入记忆在 `hexJumpQuery` 和 `hexJumpMode`。
    func presentHexJumpDialog() {
        guard !hexData.isEmpty else { NSSound.beep(); return }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.t("Jump to Offset")
        alert.informativeText = L10n.t("Enter an offset in decimal or hexadecimal.")
        alert.addButton(withTitle: L10n.t("Jump"))
        alert.addButton(withTitle: L10n.t("Cancel"))

        // 使用 1 个 AppKit 原生单选/复选框（Hexadecimal Checkbox），界面极简清爽，并带显式 Auto Layout 约束
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 64))
        container.translatesAutoresizingMaskIntoConstraints = false
        container.widthAnchor.constraint(equalToConstant: 280).isActive = true
        container.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let initialMode = hexJumpMode
        let isHexModeInitial = initialMode == 1

        let input = NSTextField(frame: NSRect(x: 0, y: 34, width: 280, height: 26))
        input.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        input.placeholderString = isHexModeInitial
            ? L10n.t("Offset (hex)")
            : L10n.t("Offset (decimal)")
        input.stringValue = hexJumpQuery
        input.isBordered = true
        input.bezelStyle = .roundedBezel

        let checkboxTarget = HexJumpCheckboxTarget()

        let hexCheckbox = NSButton(
            checkboxWithTitle: L10n.t("Hexadecimal"),
            target: checkboxTarget,
            action: #selector(HexJumpCheckboxTarget.checkboxClicked(_:))
        )
        hexCheckbox.frame = NSRect(x: 2, y: 4, width: 200, height: 22)
        hexCheckbox.state = isHexModeInitial ? .on : .off

        checkboxTarget.onStateChanged = { isHex in
            input.placeholderString = isHex
                ? L10n.t("Offset (hex)")
                : L10n.t("Offset (decimal)")
        }

        container.addSubview(input)
        container.addSubview(hexCheckbox)
        alert.accessoryView = container
        alert.window.initialFirstResponder = input

        // 模态运行后聚焦输入框；若已有输入则全选，若为空则仅聚焦（防 AppKit 误将 placeholder 错选为高亮文本）
        DispatchQueue.main.async {
            alert.window.makeFirstResponder(input)
            if !input.stringValue.isEmpty {
                input.selectText(nil)
            }
        }

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let isHexMode = hexCheckbox.state == .on
        let selectedMode = isHexMode ? 1 : 0
        let offset: Int?
        if isHexMode {
            // 十六进制：容忍 0x 前缀
            let cleaned = text.lowercased().hasPrefix("0x")
                ? String(text.dropFirst(2)) : text
            offset = Int(cleaned, radix: 16)
        } else {
            offset = Int(text)
        }
        guard let offset, offset >= 0 else { NSSound.beep(); return }
        hexJumpMode = selectedMode
        hexJumpQuery = text
        onHexEditorCommand?(.jump(to: min(offset, hexData.count - 1)))
    }

    /// 当前字节 offset 命中的匹配下标（二分）；无匹配返回 nil。
    func hexMatchIndex(containing offset: Int) -> Int? {
        var low = 0
        var high = hexMatches.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let range = hexMatches[mid]
            if offset < range.lowerBound {
                high = mid - 1
            } else if offset >= range.upperBound {
                low = mid + 1
            } else {
                return mid
            }
        }
        return nil
    }

    /// ⌘E：把当前选中字节作为十六进制查找内容。
    func useHexSelectionForFind() {
        let location = editorState.selectionLocation ?? 0
        let length = editorState.selectionLength ?? 0
        guard length > 0, location < hexData.count else { return }
        let bytes = hexData.subdata(
            in: location..<min(location + length, hexData.count)
        )
        hexFindQuery = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        hexFindMode = .hex
    }

    /// 将编辑器选择范围转换为状态栏使用的英文摘要。
    func updateSelectionSummary(_ range: NSRange) {
        guard range.length > 0,
              let swiftRange = Range(range, in: text)
        else {
            selectionSummary = nil
            return
        }
        let selection = String(text[swiftRange])
        let lines = selection.split(separator: "\n", omittingEmptySubsequences: false).count
        selectionSummary = "\(lines) \(lines == 1 ? "line" : "lines") \(selection.count) chars"
    }

    /// 当前编辑器内容的文件大小；未保存修改也能准确反映在状态栏。
    var editorFileSize: String {
        let count: Int64 = switch content {
        case .text: Int64(text.utf8.count)
        case .hex: Int64(hexData.count)
        default: 0
        }
        return ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    /// 文件扩展名作为轻量语法格式提示；无扩展名时明确显示 Plain Text。
    /// 十六进制编辑器固定显示 Hex。
    var languageLabel: String {
        if isHexMode { return "Hex" }
        let ext = URL(fileURLWithPath: path).pathExtension
        return ext.isEmpty ? "Plain Text" : ext.uppercased()
    }

    /// Markdown 源文件：可切换左右预览。
    var isMarkdownFile: Bool {
        guard case .text = content else { return false }
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "md", "markdown", "mdown", "mkd", "mdx":
            return true
        default:
            return false
        }
    }

    func noteTextChanged() {
        textRevision &+= 1
        scheduleAutoSaveIfNeeded()
    }

    /// VS Code `afterDelay`：距上次编辑 `files.auto-save-delay` 毫秒后保存。
    func scheduleAutoSaveIfNeeded() {
        cancelAutoSave()
        guard AppSettings.shared.fileAutoSave == .afterDelay else { return }
        guard canAutoSave else { return }
        let delay = AppSettings.shared.fileAutoSaveDelay
        let work = DispatchWorkItem { [weak self] in
            self?.performAutoSave()
        }
        autoSaveWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(max(0, delay)),
            execute: work
        )
    }

    /// VS Code `onFocusChange`：编辑器失去焦点时保存。
    func saveOnEditorFocusLost() {
        guard AppSettings.shared.fileAutoSave == .onFocusChange else { return }
        performAutoSave()
    }

    /// VS Code `onWindowChange`：窗口失去焦点时保存。
    func saveOnWindowLostFocus() {
        guard AppSettings.shared.fileAutoSave == .onWindowChange else { return }
        performAutoSave()
    }

    private var canAutoSave: Bool {
        guard isDirty, !hasExternalConflict else { return false }
        switch content {
        case .text, .hex: return true
        default: return false
        }
    }

    private func performAutoSave() {
        cancelAutoSave()
        guard canAutoSave else { return }
        save()
    }

    private func cancelAutoSave() {
        autoSaveWorkItem?.cancel()
        autoSaveWorkItem = nil
    }

    /// 重新读取磁盘内容并清除未保存状态。
    /// 光标/选区保存在 `editorState`，由挂载的编辑器在同步时恢复。
    func reloadFromDisk() {
        if case .hex = content {
            guard let data = FileManager.default.contents(atPath: path),
                  data.count <= Self.maxHexBytes
            else { return }
            hexData = data
            savedHexData = data
            isDirty = false
            hasExternalConflict = false
            saveError = nil
            lastDiskModificationDate = currentDiskModificationDate()
            hexMatches = []
            hexCurrentMatchIndex = 0
            onReloadHexData?()
            if !hexFindQuery.isEmpty {
                Task { await performHexSearchAsync() }
            }
            return
        }
        guard let data = FileManager.default.contents(atPath: path),
              let formatted = String(data: data, encoding: .utf8)
        else { return }
        text = formatted
        savedText = formatted
        isDirty = false
        hasExternalConflict = false
        saveError = nil
        lastDiskModificationDate = currentDiskModificationDate()
        noteTextChanged()
        onReloadEditorText?()
    }

    /// 用户选择重新载入磁盘内容，抛弃本地未保存修改。
    func resolveConflictWithReload() {
        reloadFromDisk()
    }

    /// 用户选择保留本地未保存修改，忽略外部变动警告。
    func dismissExternalConflict() {
        hasExternalConflict = false
    }

    /// 获取当前磁盘文件的修改时间。
    private func currentDiskModificationDate() -> Date? {
        let url = URL(fileURLWithPath: path)
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// 开始监听磁盘文件及所在目录的变更。
    private func startFileWatcher() {
        stopFileWatcher()

        let fileManager = FileManager.default
        var pathsToWatch: [String] = []
        if fileManager.fileExists(atPath: path) {
            pathsToWatch.append(path)
        }
        let parentDir = (path as NSString).deletingLastPathComponent
        if !parentDir.isEmpty, fileManager.fileExists(atPath: parentDir) {
            pathsToWatch.append(parentDir)
        }

        for watchPath in pathsToWatch {
            let descriptor = open(watchPath, O_EVTONLY)
            guard descriptor >= 0 else { continue }

            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .delete, .rename, .extend, .attrib],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                self?.scheduleCheckDiskChanges()
            }
            source.setCancelHandler {
                close(descriptor)
            }
            watcherSources.append(source)
            source.resume()
        }
    }

    /// 停止文件变动监听。
    private nonisolated func stopFileWatcher() {
        watchDebounceWorkItem?.cancel()
        watchDebounceWorkItem = nil
        autoSaveWorkItem?.cancel()
        autoSaveWorkItem = nil
        let sources = watcherSources
        watcherSources = []
        sources.forEach { $0.cancel() }
    }

    /// 监听应用焦点恢复（切回前台），检查磁盘变动。
    private func setupAppFocusObservation() {
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.checkDiskChanges()
            }
            .store(in: &activeCancellables)
        NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let window = note.object as? NSWindow,
                      window.identifier?.rawValue.hasPrefix("main") == true
                else { return }
                self?.saveOnWindowLostFocus()
            }
            .store(in: &activeCancellables)
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.saveOnWindowLostFocus()
            }
            .store(in: &activeCancellables)
    }

    /// 防抖调度磁盘变更检查。
    private func scheduleCheckDiskChanges() {
        watchDebounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.checkDiskChanges()
        }
        watchDebounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: workItem)
    }

    /// 检查磁盘文件变动并根据本地 dirty 状态进行静默重载或提示冲突。
    func checkDiskChanges() {
        if case .image = content {
            reloadImageFromDiskIfChanged()
            return
        }
        if case .hex = content {
            checkHexDiskChanges()
            return
        }
        guard case .text = content, !isInternalSaving else { return }
        guard let diskDate = currentDiskModificationDate() else { return }

        guard let lastDate = lastDiskModificationDate else {
            lastDiskModificationDate = diskDate
            return
        }

        // 修改时间早于或等于已知的修改时间，说明无新变动
        guard diskDate > lastDate else { return }

        // 读取新数据
        guard let data = FileManager.default.contents(atPath: path),
              let newContent = String(data: data, encoding: .utf8)
        else { return }

        // 内容与当前基线 savedText 相同（例如仅仅修改了时间戳），则不需要重载
        if newContent == savedText {
            lastDiskModificationDate = diskDate
            return
        }

        lastDiskModificationDate = diskDate
        if !isDirty {
            // 本地无改动：静默重载
            text = newContent
            savedText = newContent
            isDirty = false
            saveError = nil
            hasExternalConflict = false
            noteTextChanged()
            onReloadEditorText?()
        } else {
            // 本地有改动：显示冲突提示条
            hasExternalConflict = true
            cancelAutoSave()
        }
    }

    /// 图片没有编辑态；外部字节变化后直接替换预览，并继续监听原路径。
    private func reloadImageFromDiskIfChanged() {
        guard let data = FileManager.default.contents(atPath: path) else { return }
        let fingerprint = data.hashValue
        guard fingerprint != imageFingerprint, let image = NSImage(data: data) else { return }
        imageFingerprint = fingerprint
        lastDiskModificationDate = currentDiskModificationDate()
        content = .image(image)
    }

    /// 十六进制编辑模式的磁盘变动检查：与文本模式同策略——本地无改动时静默重载，
    /// 有未保存修改时提示冲突条。
    private func checkHexDiskChanges() {
        guard !isInternalSaving else { return }
        guard let diskDate = currentDiskModificationDate() else { return }
        guard let lastDate = lastDiskModificationDate else {
            lastDiskModificationDate = diskDate
            return
        }
        guard diskDate > lastDate else { return }
        guard let data = FileManager.default.contents(atPath: path) else { return }

        // 内容与基线相同（例如仅修改了时间戳），无需重载
        if data == savedHexData {
            lastDiskModificationDate = diskDate
            return
        }

        lastDiskModificationDate = diskDate
        if !isDirty {
            // 本地无改动：静默重载
            hexData = data
            savedHexData = data
            isDirty = false
            saveError = nil
            hasExternalConflict = false
            // 匹配位置已失效，重新搜索
            hexMatches = []
            hexCurrentMatchIndex = 0
            onReloadHexData?()
            if !hexFindQuery.isEmpty {
                Task { await performHexSearchAsync() }
            }
        } else {
            // 本地有改动：显示冲突提示条
            hasExternalConflict = true
            cancelAutoSave()
        }
    }
}
