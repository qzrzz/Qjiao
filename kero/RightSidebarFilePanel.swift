//
//  RightSidebarFilePanel.swift
//  kero
//

import AppKit
import Combine
import QuickLook
import QuickLookThumbnailing
import QuickLookUI

// MARK: - Quick Look Manager

/// 系统原生 Quick Look (快速预览) 管理类，支持 QLPreviewPanel 弹窗与数据源绑定。
@MainActor
private final class QuickLookManager: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookManager()
    private var currentURLs: [URL] = []

    /// 打开或更新当前 Quick Look 预览文件集合。
    func preview(urls: [URL]) {
        guard !urls.isEmpty else {
            close()
            return
        }
        self.currentURLs = urls
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared() {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            if !panel.isVisible {
                panel.makeKeyAndOrderFront(nil)
            }
        } else if let panel = QLPreviewPanel.shared() {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    /// 切换预览窗口开/关：已打开时关闭，未打开时开窗预览。
    func togglePreview(urls: [URL]) {
        if isVisible {
            close()
        } else {
            preview(urls: urls)
        }
    }

    /// 关闭 Quick Look 预览窗口。
    func close() {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
        }
        currentURLs = []
    }

    /// 当前 Quick Look 窗口是否可见。
    var isVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && (QLPreviewPanel.shared()?.isVisible ?? false)
    }

    // MARK: - QLPreviewPanelDataSource

    @objc nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            currentURLs.count
        }
    }

    @objc nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated {
            guard index >= 0 && index < currentURLs.count else { return nil }
            return currentURLs[index] as NSURL
        }
    }
}

// MARK: - Native Files / CWD Panel

/// Files / CWD 面板：纯 AppKit 管理标题栏、筛选栏、⌘F 三态路由、树表格、项目搜索与缩略图预览。
final class NativeFileTreePanelView: NSView, NSTextFieldDelegate {
    private let manager: TerminalManager
    private let model: FileTreeModel
    private let findModel: FilesFindModel
    private let git: GitStatusModel
    private let onImageBuild: ([String]) -> Void

    private let headerDrag = WindowDragNSView()
    private let headerInfo = FileTreeHeaderInfoView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let searchButton = NativeSidebarButton()
    private let filterButton = NativeSidebarButton()
    private let sortButton = NativeSidebarButton()
    private let finderButton = NativeSidebarButton()

    private let filterBox = NSView()
    private let filterIcon = NSImageView()
    private let filterField = NSTextField()
    private let clearFilterButton = NativeSidebarButton()
    private let closeFilterButton = NativeSidebarButton()

    private let contentHost = NSView()
    private let table = NativeFileTreeTable()
    private var findView: NativeFilesFindView?
    private let emptyBox = NSView()
    private let emptyIcon = NSImageView()
    private let emptyLabel = NSTextField(labelWithString: "")

    private var subscriptions = Set<AnyCancellable>()
    private var eventMonitor: Any?
    private var hoverArea: NSTrackingArea?
    private var refreshScheduled = false

    private var isFilterActive = false
    private var filterQuery = ""
    private var isPanelHovered = false
    private var isFilesSearchFieldFocused = false
    private var isFilesSearchInputFocused = false

    private var quickPreviewPath: String?
    private var previewRequest: QLThumbnailGenerator.Request?
    private weak var activeAnchorView: NSView?
    private var activeAnchorPath: String?

    private var lastPanelTab: RightPanel?
    private var lastMode: FilePanelMode?
    private var lastSelectedPaths: Set<String> = []
    private var lastRootPath = ""

    /// 测试用 Quick Look 开关拦截回调；默认走系统 `QuickLookManager`。
    var onQuickLookToggle: (([URL]) -> Void)?
    /// 测试用缩略图状态变更钩子。
    var onQuickPreviewRequest: ((String?) -> Void)?

    override var isFlipped: Bool { true }

    init(
        manager: TerminalManager,
        model: FileTreeModel,
        findModel: FilesFindModel,
        git: GitStatusModel,
        onImageBuild: @escaping ([String]) -> Void
    ) {
        self.manager = manager
        self.model = model
        self.findModel = findModel
        self.git = git
        self.onImageBuild = onImageBuild
        super.init(frame: .zero)
        setupViews()
        configureActions()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func setupViews() {
        for label in [titleLabel, subtitleLabel] {
            label.usesSingleLineMode = true
        }
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.lineBreakMode = .byTruncatingHead

        headerInfo.addSubview(titleLabel)
        headerInfo.addSubview(subtitleLabel)
        headerInfo.onActivate = { [weak self] in
            guard let self, manager.filePanelMode == .tree else { return }
            table.takeFocus()
        }
        headerInfo.onMenu = { [weak self] in
            self?.makeBlankContextMenu()
        }

        filterBox.wantsLayer = true
        filterBox.layer?.cornerRadius = 6
        filterBox.isHidden = true

        filterIcon.image = NSImage(systemSymbolName: "line.3.horizontal.decrease", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        filterIcon.contentTintColor = .secondaryLabelColor

        filterField.isEditable = true
        filterField.isSelectable = true
        filterField.isBordered = false
        filterField.isBezeled = false
        filterField.drawsBackground = false
        filterField.focusRingType = .none
        filterField.usesSingleLineMode = true
        filterField.lineBreakMode = .byClipping
        filterField.delegate = self

        [filterIcon, filterField, clearFilterButton, closeFilterButton].forEach(filterBox.addSubview)

        emptyIcon.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .regular))
        emptyIcon.contentTintColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.usesSingleLineMode = true
        emptyBox.addSubview(emptyIcon)
        emptyBox.addSubview(emptyLabel)
        emptyBox.isHidden = true

        contentHost.addSubview(table)
        contentHost.addSubview(emptyBox)

        [headerDrag, headerInfo, searchButton, filterButton, sortButton, finderButton, filterBox, contentHost]
            .forEach(addSubview)
    }

    private func configureActions() {
        searchButton.onInvoke = { [weak self] in
            guard let self else { return }
            manager.filePanelMode = manager.filePanelMode == .search ? .tree : .search
            if manager.filePanelMode == .search {
                findModel.focusSearchField()
            } else {
                table.takeFocus()
            }
            refresh()
        }

        filterButton.onInvoke = { [weak self] in
            guard let self else { return }
            if manager.filePanelMode == .search {
                manager.filePanelMode = .tree
                activateFilterField()
            } else if isFilterActive {
                dismissFilter()
            } else {
                activateFilterField()
            }
        }

        sortButton.onInvoke = { [weak self] in
            guard let self else { return }
            makeSortMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sortButton.bounds.height + 2), in: sortButton)
        }
        sortButton.onMenu = { [weak self] in self?.makeSortMenu() }

        finderButton.onInvoke = { [weak self] in
            guard let self, !model.rootPath.isEmpty else { return }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.rootPath)])
        }

        clearFilterButton.onInvoke = { [weak self] in
            guard let self else { return }
            filterQuery = ""
            filterField.stringValue = ""
            filterField.currentEditor()?.string = ""
            refresh()
        }

        closeFilterButton.onInvoke = { [weak self] in
            self?.dismissFilter()
        }

        table.onAnchor = { [weak self] path, view in
            guard let self else { return }
            activeAnchorPath = path
            activeAnchorView = view
            if let view {
                updateQuickPreviewState(anchorView: view)
            } else {
                closeQuickPreview()
            }
        }
        table.decoration = { [weak self] item in
            guard let self, AppSettings.shared.filesGitDecorations, !item.isDraft, !item.isLoading else { return nil }
            return git.fileDecoration(for: item.path, isDirectory: item.isDirectory)
        }
        table.onOpen = { [weak self] item in self?.manager.openFile(item.path) }
        table.onRename = { [weak self] oldPath, newPath in self?.manager.fileRenamed(from: oldPath, to: newPath) }
        table.onMutation = { [weak self] in self?.git.refresh(includeDetails: false) }
        table.onMenu = { [weak self] item in self?.makeTreeMenu(for: item) }
        table.onMove = { [weak self] paths, directory in
            guard let self else { return }
            confirmAndPerformMove(sources: paths, targetDir: directory, model: model) { [weak self] oldPath, newPath in
                self?.manager.fileRenamed(from: oldPath, to: newPath)
            }
        }
    }

    // MARK: - Lifecycle

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        subscriptions.removeAll()
        guard window != nil else {
            deactivatePanel()
            return
        }
        subscribe()
        syncActivity()
        refresh()
    }

    override func viewDidHide() {
        super.viewDidHide()
        deactivatePanel()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        syncActivity()
        refresh()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let hovering = visibleRect.contains(point)
            if hovering != isPanelHovered {
                isPanelHovered = hovering
                if hovering { updateQuickPreviewState() } else { closeQuickPreview() }
            }
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isPanelHovered = true
        updateQuickPreviewState()
    }

    override func mouseExited(with event: NSEvent) {
        isPanelHovered = false
        closeQuickPreview()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func subscribe() {
        for publisher in [
            manager.objectWillChange.eraseToAnyPublisher(),
            model.objectWillChange.eraseToAnyPublisher(),
            git.objectWillChange.eraseToAnyPublisher(),
            AppSettings.shared.objectWillChange.eraseToAnyPublisher(),
            Theme.changes.objectWillChange.eraseToAnyPublisher(),
            L10n.shared.objectWillChange.eraseToAnyPublisher()
        ] {
            publisher.sink { [weak self] in self?.scheduleRefresh() }.store(in: &subscriptions)
        }
    }

    private func syncActivity() {
        let visible = window != nil && !isHiddenOrHasHiddenAncestor
        if visible {
            setupKeyboardMonitor()
        } else {
            deactivatePanel()
        }
    }

    private func deactivatePanel() {
        removeKeyboardMonitor()
        isPanelHovered = false
        QuickLookManager.shared.close()
        closeQuickPreview()
        if let findView {
            findView.disconnect()
            findView.removeFromSuperview()
            self.findView = nil
            isFilesSearchFieldFocused = false
            isFilesSearchInputFocused = false
        }
        table.disconnect()
    }

    func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            refreshScheduled = false
            refresh()
        }
    }

    // MARK: - Rendering

    /// 根据当前 Filter 过滤已在 Tree 中存在的节点，同时保留匹配节点的所有父路径。
    var filteredItems: [FileTreeModel.Item] {
        let trimmed = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isFilterActive, !trimmed.isEmpty else {
            return model.items
        }

        let items = model.items
        var keep = Set<String>()
        var matchingFolderDepth: Int?
        for item in items {
            if let depth = matchingFolderDepth, item.depth <= depth { matchingFolderDepth = nil }
            if matchingFolderDepth != nil {
                keep.insert(item.path)
            } else if !item.isDraft, item.name.localizedCaseInsensitiveContains(trimmed) {
                keep.insert(item.path)
                if item.isDirectory { matchingFolderDepth = item.depth }
            }
        }
        let paths = Set(items.map(\.path))
        for path in keep {
            var parent = (path as NSString).deletingLastPathComponent
            while !parent.isEmpty && parent != "/" && parent != model.rootPath {
                if paths.contains(parent), !keep.insert(parent).inserted { break }
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        return items.filter { keep.contains($0.path) }
    }

    private var currentFilePath: String? {
        guard case .file(let file)? = manager.selectedProject?.focusedContent else { return nil }
        return file.path
    }

    private var isFilterFieldFocused: Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder === filterField || (filterField.currentEditor() != nil && filterField.currentEditor() === responder)
    }

    func refresh() {
        guard window != nil else { return }

        if lastPanelTab != manager.panelTab {
            lastPanelTab = manager.panelTab
            if manager.panelTab != .files && manager.panelTab != .cwd {
                dismissFilter()
                QuickLookManager.shared.close()
                closeQuickPreview()
            }
        }

        if lastMode != manager.filePanelMode {
            lastMode = manager.filePanelMode
            if manager.filePanelMode != .tree {
                closeQuickPreview()
            }
        }

        if lastRootPath != model.rootPath {
            lastRootPath = model.rootPath
            closeQuickPreview()
        }

        if lastSelectedPaths != model.selectedPaths {
            lastSelectedPaths = model.selectedPaths
            updateQuickPreviewState()
            if QuickLookManager.shared.isVisible {
                let fileURLs = model.selectedItems
                    .filter { !$0.isDirectory && !$0.isDraft }
                    .map { URL(fileURLWithPath: $0.path) }
                if !fileURLs.isEmpty {
                    QuickLookManager.shared.preview(urls: fileURLs)
                }
            }
        }

        updateHeaderAndLocalizedStrings()
        refreshAppearance()

        let inSearch = manager.filePanelMode == .search
        if inSearch {
            filterBox.isHidden = true
            table.isHidden = true
            emptyBox.isHidden = true
            mountSearchView()
        } else {
            unmountSearchView()
            let visible = filteredItems
            let hasFilterText = isFilterActive && !filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            filterBox.isHidden = !isFilterActive
            clearFilterButton.isHidden = filterQuery.isEmpty
            if visible.isEmpty && hasFilterText {
                table.isHidden = true
                emptyBox.isHidden = false
            } else {
                emptyBox.isHidden = true
                table.isHidden = false
                table.selectedFilePath = currentFilePath
                table.display(visible, model: model)
            }
        }
        needsLayout = true
    }

    private func mountSearchView() {
        let view: NativeFilesFindView
        if let existing = findView {
            view = existing
        } else {
            view = NativeFilesFindView(model: findModel)
            view.onOpenMatch = { [weak manager] path, line, col in
                manager?.openFile(path, line: line, column: col)
            }
            view.onInputFocusChanged = { [weak self] searchFocused, anyInputFocused in
                self?.isFilesSearchFieldFocused = searchFocused
                self?.isFilesSearchInputFocused = anyInputFocused
            }
            findView = view
            contentHost.addSubview(view)
        }
        view.configure(root: model.rootPath)
    }

    private func unmountSearchView() {
        guard let findView else { return }
        findView.disconnect()
        findView.removeFromSuperview()
        self.findView = nil
        isFilesSearchFieldFocused = false
        isFilesSearchInputFocused = false
    }

    private func updateHeaderAndLocalizedStrings() {
        titleLabel.stringValue = model.rootName
        titleLabel.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.titleSize, weight: .semibold)
        let displayedPath: String
        if model.rootPath.isEmpty {
            displayedPath = "—"
        } else if AppSettings.shared.displayShortDirPath {
            displayedPath = (model.rootPath as NSString).abbreviatingWithTildeInPath
        } else {
            displayedPath = model.rootPath
        }
        subtitleLabel.stringValue = displayedPath
        subtitleLabel.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
        subtitleLabel.toolTip = model.rootPath

        searchButton.configure(
            "magnifyingglass",
            label: L10n.t(manager.filePanelMode == .search ? "Switch to File Tree (⇧⌘F)" : "Search in Files (⇧⌘F)"),
            active: manager.filePanelMode == .search
        )
        filterButton.configure(
            "line.3.horizontal.decrease",
            label: L10n.t("Filter files (⌘F)"),
            active: isFilterActive
        )
        sortButton.configure(
            "arrow.up.arrow.down",
            label: L10n.t("Sort files"),
            active: model.sortCriteria != .name || !model.sortAscending
        )
        finderButton.configure("finder", label: L10n.t("Reveal in Finder"))
        finderButton.isEnabled = !model.rootPath.isEmpty

        filterField.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .regular)
        filterField.placeholderString = L10n.t("Filter files…")
        filterField.setAccessibilityLabel(filterField.placeholderString)
        clearFilterButton.configure("xmark.circle.fill", label: L10n.t("Clear filter"))
        closeFilterButton.configure("xmark", label: L10n.t("Close filter (Esc)"))

        emptyLabel.stringValue = L10n.t("No matching files")
        emptyLabel.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
    }

    private func refreshAppearance() {
        titleLabel.textColor = Theme.foreground
        subtitleLabel.textColor = Theme.secondaryForeground
        filterField.textColor = Theme.foreground
        effectiveAppearance.performAsCurrentDrawingAppearance {
            filterBox.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let titleFont = titleLabel.font ?? .systemFont(ofSize: SidebarTypography.titleSize, weight: .semibold)
        let captionFont = subtitleLabel.font ?? .systemFont(ofSize: SidebarTypography.captionSize)
        let titleHeight = ceil(titleFont.ascender - titleFont.descender)
        let captionHeight = model.rootPath.isEmpty ? 0 : max(15, ceil(captionFont.ascender - captionFont.descender))
        let headerTextHeight = max(22, titleHeight + (captionHeight > 0 ? 1 + captionHeight : 0))
        let headerHeight = 8 + headerTextHeight + 8

        headerDrag.frame = NSRect(x: 0, y: 0, width: width, height: headerHeight)
        let buttonsWidth: CGFloat = 22 * 4 + 6 * 3
        let infoWidth = max(0, width - 24 - buttonsWidth - 6)
        headerInfo.frame = NSRect(x: 12, y: 8, width: infoWidth, height: headerTextHeight)
        titleLabel.frame = NSRect(x: 0, y: 0, width: infoWidth, height: titleHeight)
        subtitleLabel.isHidden = captionHeight == 0
        subtitleLabel.frame = NSRect(x: 0, y: titleHeight + 1, width: infoWidth, height: captionHeight)

        let buttonY = floor((headerHeight - 22) / 2)
        var bx = width - 12 - 22
        for button in [finderButton, sortButton, filterButton, searchButton] {
            button.frame = NSRect(x: bx, y: buttonY, width: 22, height: 22)
            bx -= 28
        }

        var contentTop = headerHeight
        if !filterBox.isHidden {
            let boxHeight: CGFloat = 28
            let boxWidth = max(0, width - 20)
            filterBox.frame = NSRect(x: 10, y: contentTop, width: boxWidth, height: boxHeight)
            filterIcon.frame = NSRect(x: 8, y: 7, width: 14, height: 14)
            closeFilterButton.frame = NSRect(x: max(0, boxWidth - 24), y: 5, width: 18, height: 18)
            var fieldRight = closeFilterButton.frame.minX - 4
            if !clearFilterButton.isHidden {
                clearFilterButton.frame = NSRect(x: max(0, closeFilterButton.frame.minX - 20), y: 5, width: 18, height: 18)
                fieldRight = clearFilterButton.frame.minX - 4
            }
            let fieldStart: CGFloat = 26
            filterField.frame = NSRect(x: fieldStart, y: 5, width: max(0, fieldRight - fieldStart), height: 18)
            contentTop += boxHeight + 6
        }

        contentHost.frame = NSRect(x: 0, y: contentTop, width: width, height: max(0, bounds.height - contentTop))
        let contentBounds = contentHost.bounds
        table.frame = contentBounds
        findView?.frame = contentBounds
        emptyBox.frame = contentBounds
        emptyIcon.frame = NSRect(x: floor((contentBounds.width - 24) / 2), y: 24, width: 24, height: 22)
        let emptyTextHeight = ceil(emptyLabel.intrinsicContentSize.height)
        emptyLabel.frame = NSRect(x: 12, y: 52, width: max(0, contentBounds.width - 24), height: emptyTextHeight)
    }

    // MARK: - Menus

    private func makeTreeMenu(for item: FileTreeModel.Item?) -> NSMenu {
        NativeFileTreeMenus(
            model: model,
            manager: manager,
            git: git,
            session: manager.selectedSession,
            visible: filteredItems,
            openFile: { [weak manager] path in manager?.openFile(path) },
            openToSide: { [weak manager] path in manager?.openFileToSide(path) },
            onImageBuild: onImageBuild
        ).menu(for: item)
    }

    private func makeBlankContextMenu() -> NSMenu? {
        guard !model.rootPath.isEmpty else { return nil }
        return makeTreeMenu(for: nil)
    }

    private func makeSortMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let criteriaHeader = NSMenuItem.sectionHeader(title: L10n.t("Sort By"))
        menu.addItem(criteriaHeader)
        for (title, criteria) in [
            ("File Name", FileTreeModel.FileSortCriteria.name),
            ("Modification Date", .date),
            ("Size", .size)
        ] {
            let item = NativeMenuAction.item(title: L10n.t(title), checked: model.sortCriteria == criteria) { [weak self] in
                self?.model.setSortCriteria(criteria)
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: L10n.t("Order")))
        for (title, ascending) in [("Ascending", true), ("Descending", false)] {
            let item = NativeMenuAction.item(title: L10n.t(title), checked: model.sortAscending == ascending) { [weak self] in
                self?.model.setSortAscending(ascending)
            }
            menu.addItem(item)
        }
        return menu
    }

    // MARK: - Filter Control & NSTextFieldDelegate

    func activateFilterField() {
        isFilterActive = true
        refresh()
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(filterField)
        filterField.selectText(nil)
    }

    func dismissFilter() {
        let wasFocused = isFilterFieldFocused
        filterQuery = ""
        filterField.stringValue = ""
        filterField.currentEditor()?.string = ""
        isFilterActive = false
        refresh()
        if wasFocused {
            table.takeFocus()
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === filterField else { return }
        filterQuery = filterField.currentEditor()?.string ?? filterField.stringValue
        refresh()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === filterField, !textView.hasMarkedText() else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            dismissFilter()
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            table.takeFocus()
            if let target = model.moveSelection(direction: .down, shift: false, visibleItems: filteredItems) {
                table.reveal(target)
            }
            return true
        }
        return false
    }

    // MARK: - Keyboard Routing

    private func setupKeyboardMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return handleKeyDown(event)
        }
    }

    private func removeKeyboardMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let window = self.window,
              event.window == nil || event.window === window,
              window.isKeyWindow || event.window === window,
              !isHiddenOrHasHiddenAncestor,
              manager.isPanelVisible,
              (manager.panelTab == .files || manager.panelTab == .cwd),
              !Self.isSheetOrModalPresented(event, hostWindow: window)
        else { return event }

        let relevantFlags = event.modifierFlags.intersection([.command, .shift, .option, .control])

        // 1. Files 内部 ⌘F 三态：
        // 文件树 → Filter；Filter 输入框 → Search；Search 主输入框 → 文件树。
        if relevantFlags == .command,
           (event.keyCode == 3 || event.charactersIgnoringModifiers?.lowercased() == "f") {
            if manager.filePanelMode == .tree, isFilterFieldFocused {
                dismissFilter()
                manager.filePanelMode = .search
                findModel.focusSearchField()
                refresh()
                return nil
            }
            if manager.filePanelMode == .search, isFilesSearchFieldFocused {
                isFilesSearchFieldFocused = false
                isFilesSearchInputFocused = false
                manager.filePanelMode = .tree
                refresh()
                table.takeFocus()
                return nil
            }
            if manager.filePanelMode == .search, isSearchPanelActive() {
                findModel.focusSearchField()
                return nil
            }
            if isFilesTreeActiveOrFocused() {
                activateFilterField()
                return nil
            }
        }

        // 2. 文件树快捷操作（无菜单栏的独立测试环境也响应 ⌘A / ⌘C / ⌘V）
        if relevantFlags == .command,
           manager.filePanelMode == .tree,
           !isFilterFieldFocused,
           model.renamingPath == nil,
           model.draft == nil,
           isFilesTreeActiveOrFocused() {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a":
                model.selectAllVisible(visibleItems: filteredItems)
                return nil
            case "c":
                guard !model.selectedItems.isEmpty else { return event }
                model.copySelectionToPasteboard()
                return nil
            case "v":
                guard FileTreeModel.canPasteFromPasteboard else { return event }
                model.pasteFromPasteboard()
                return nil
            default:
                break
            }
        }

        // 3. 方向键移动选择与 Shift 多选 (keyCode: 123 左, 124 右, 125 下, 126 上)
        if (relevantFlags.isEmpty || relevantFlags == .shift),
           manager.filePanelMode == .tree,
           model.renamingPath == nil,
           model.draft == nil,
           (123...126).contains(event.keyCode) {
            let isFilterFocusMove = isFilterFieldFocused && event.keyCode == 125
            if isFilesTreeActiveOrFocused() || isFilterFocusMove {
                let direction: FileTreeModel.ArrowDirection
                switch event.keyCode {
                case 123: direction = .left
                case 124: direction = .right
                case 125: direction = .down
                case 126: direction = .up
                default: return event
                }
                let isShift = relevantFlags.contains(.shift)
                table.takeFocus()
                if let targetItem = model.moveSelection(direction: direction, shift: isShift, visibleItems: filteredItems) {
                    table.reveal(targetItem)
                }
                return nil
            }
        }

        // 4. 字母数字按键文件定位 (a-z, 0-9)：在非 Filter 激活且非内联编辑状态下触发
        if (relevantFlags.isEmpty || relevantFlags == .shift),
           manager.filePanelMode == .tree,
           !isFilterActive,
           !isFilterFieldFocused,
           model.renamingPath == nil,
           model.draft == nil,
           isFilesTreeActiveOrFocused() {
            if let chars = event.charactersIgnoringModifiers, chars.count == 1,
               let scalar = chars.unicodeScalars.first,
               CharacterSet.alphanumerics.contains(scalar) {
                jumpToNextItem(startingWith: Character(chars.lowercased()))
                return nil
            }
        }

        // 5. 空格键：触发/切换系统 Quick Look 文件快速预览
        if relevantFlags.isEmpty, event.keyCode == 49 || event.charactersIgnoringModifiers == " ",
           manager.filePanelMode == .tree,
           !isFilterActive,
           !isFilterFieldFocused,
           model.renamingPath == nil,
           model.draft == nil,
           isFilesTreeActiveOrFocused() {
            let fileURLs = model.selectedItems
                .filter { !$0.isDirectory && !$0.isDraft }
                .map { URL(fileURLWithPath: $0.path) }
            if !fileURLs.isEmpty {
                if let onQuickLookToggle {
                    onQuickLookToggle(fileURLs)
                } else {
                    QuickLookManager.shared.togglePreview(urls: fileURLs)
                }
                return nil
            }
        }

        // 6. 回车键 (Return / Enter)：在单选且非内联编辑/新建状态下触发就地重命名
        if relevantFlags.isEmpty, (event.keyCode == 36 || event.keyCode == 76),
           manager.filePanelMode == .tree,
           !isFilterFieldFocused,
           model.renamingPath == nil,
           model.draft == nil,
           isFilesTreeActiveOrFocused() {
            if model.selectedPaths.count == 1, let targetItem = model.selectedItems.first {
                model.beginRename(targetItem)
                return nil
            }
        }

        return event
    }

    /// 根据首字母定位并选中目标文件，连续触发时在相同首字母文件间循环切换。
    private func jumpToNextItem(startingWith char: Character) {
        let prefix = String(char).lowercased()
        let visible = filteredItems.filter { !$0.isDraft }
        let candidates = visible.filter { $0.name.lowercased().hasPrefix(prefix) }
        guard !candidates.isEmpty else { return }

        let targetItem: FileTreeModel.Item
        if let currentPath = model.selectedPaths.first,
           let selectedIndexInCandidates = candidates.firstIndex(where: { $0.path == currentPath }) {
            let nextIndex = (selectedIndexInCandidates + 1) % candidates.count
            targetItem = candidates[nextIndex]
        } else if let currentPath = model.selectedPaths.first,
                  let currentIndexInVisible = visible.firstIndex(where: { $0.path == currentPath }),
                  let firstCandidateAfter = candidates.first(where: { candidate in
                      visible.firstIndex(where: { $0.path == candidate.path }).map { $0 > currentIndexInVisible } ?? false
                  }) {
            targetItem = firstCandidateAfter
        } else {
            targetItem = candidates[0]
        }

        model.selectClick(targetItem, modifiers: [], visibleItems: filteredItems)
        table.reveal(targetItem, centered: true)
    }

    private static func isSheetOrModalPresented(_ event: NSEvent?, hostWindow: NSWindow) -> Bool {
        if event?.window?.isSheet == true || hostWindow.attachedSheet != nil { return true }
        if NSApp.windows.contains(where: { $0.isSheet && $0.isVisible }) { return true }
        return NSApp.modalWindow != nil
    }

    private func isSearchPanelActive() -> Bool {
        if isFilesSearchInputFocused { return true }
        guard let responder = window?.firstResponder as? NSView else { return false }
        if let findView, responder.isDescendant(of: findView) { return true }
        return responder.isDescendant(of: self)
    }

    private func isFilesTreeActiveOrFocused() -> Bool {
        guard let window,
              !isHiddenOrHasHiddenAncestor,
              manager.isPanelVisible,
              (manager.panelTab == .files || manager.panelTab == .cwd),
              manager.filePanelMode == .tree,
              !Self.isSheetOrModalPresented(nil, hostWindow: window),
              model.renamingPath == nil,
              model.draft == nil
        else { return false }

        if table.hasTreeFocus { return true }
        if isFilterFieldFocused { return true }

        if let responder = window.firstResponder as? NSView {
            let className = String(describing: type(of: responder))
            if responder is NSTextView || responder is NSTextField
                || responder is KeroTerminalView || responder is FocusReportingTextView
                || className.contains("FieldEditor")
                || className.contains("Ghostty") || className.contains("STTextView") {
                return false
            }
            if responder.isDescendant(of: self) {
                return true
            }
        }
        return false
    }

    // MARK: - Floating Quick Preview Helper

    private func isPreviewableFile(_ path: String) -> Bool {
        isImageFile(path) || isVideoFile(path)
    }

    private func isImageFile(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        let imageExts: Set<String> = [
            "png", "jpg", "jpeg", "gif", "webp", "heic", "heif",
            "tiff", "bmp", "svg", "ico", "icns", "avif", "psd"
        ]
        return imageExts.contains(ext)
    }

    private func isVideoFile(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        let videoExts: Set<String> = [
            "mp4", "mov", "m4v", "mkv", "avi", "webm", "flv", "wmv"
        ]
        return videoExts.contains(ext)
    }

    private func closeQuickPreview() {
        if let previewRequest { QLThumbnailGenerator.shared.cancel(previewRequest) }
        previewRequest = nil
        quickPreviewPath = nil
        onQuickPreviewRequest?(nil)
        FilePreviewPopoverManager.shared.close()
    }

    private func updateQuickPreviewState(anchorView: NSView? = nil) {
        guard isPanelHovered, manager.filePanelMode == .tree,
              model.selectedPaths.count == 1, let path = model.selectedPaths.first,
              activeAnchorPath == path, let view = anchorView ?? activeAnchorView, let window = view.window,
              isPreviewableFile(path) else {
            closeQuickPreview()
            return
        }
        guard quickPreviewPath != path else { return }
        closeQuickPreview()
        quickPreviewPath = path
        onQuickPreviewRequest?(path)
        let video = isVideoFile(path)
        FilePreviewPopoverManager.shared.show(for: path, targetView: view, image: nil, isVideo: video, isLoading: true)
        let scale = window.screen?.backingScaleFactor ?? window.backingScaleFactor
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: path),
            size: CGSize(width: 260, height: 260),
            scale: scale,
            representationTypes: .thumbnail
        )
        previewRequest = request
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
            DispatchQueue.main.async {
                guard self.previewRequest === request, self.quickPreviewPath == path, self.isPanelHovered,
                      self.activeAnchorPath == path, let anchor = self.activeAnchorView, anchor.window != nil else { return }
                self.previewRequest = nil
                let image = rep?.nsImage ?? (self.isImageFile(path) ? NSImage(contentsOfFile: path) : nil)
                FilePreviewPopoverManager.shared.show(for: path, targetView: anchor, image: image, isVideo: video, isLoading: false)
            }
        }
    }
}

private final class FileTreeHeaderInfoView: NSView {
    var onActivate: () -> Void = {}
    var onMenu: () -> NSMenu? = { nil }
    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            super.mouseDown(with: event)
            return
        }
        onActivate()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenu()
    }
}

// MARK: - package.json scripts 菜单缓存

/// 按路径 + mtime/size 缓存 package.json scripts，避免树刷新时反复读盘。
@MainActor
enum PackageJSONScriptsCache {
    private struct Entry {
        var modificationDate: Date?
        var size: UInt64?
        var scripts: [SidebarProbe.PackageScript]
    }

    private static var entries: [String: Entry] = [:]
    private static var mru: [String] = []
    private static let maxEntries = 16

    static func scripts(at packageJSONPath: String) -> [SidebarProbe.PackageScript] {
        let directory = (packageJSONPath as NSString).deletingLastPathComponent
        let state = SidebarProbe.packageFileState(directory: directory)
        if let hit = entries[packageJSONPath],
           hit.modificationDate == state.modificationDate,
           hit.size == state.size {
            touch(packageJSONPath)
            return hit.scripts
        }
        let scripts = SidebarProbe.loadPackageScripts(directory: directory)
        entries[packageJSONPath] = Entry(
            modificationDate: state.modificationDate,
            size: state.size,
            scripts: scripts
        )
        touch(packageJSONPath)
        evict()
        return scripts
    }

    private static func touch(_ path: String) {
        mru.removeAll { $0 == path }
        mru.append(path)
    }

    private static func evict() {
        while mru.count > maxEntries {
            let evict = mru.removeFirst()
            entries.removeValue(forKey: evict)
        }
    }
}

// MARK: - Drag and Drop Move Helpers

/// 校验并弹出确认移动对话框（NSAlert），用户确认后执行移动操作。
/// 若目标位置存在同名文件，会先弹出覆盖确认对话框。
@MainActor
func confirmAndPerformMove(
    sources: [String],
    targetDir: String,
    model: FileTreeModel,
    onRename: ((_ oldPath: String, _ newPath: String) -> Void)?
) {
    let rootAtDrop = model.rootPath
    let normalizedTarget = (targetDir as NSString).standardizingPath
    let validSources = sources.filter { srcPath in
        let normalizedSource = (srcPath as NSString).standardizingPath
        let srcDir = (normalizedSource as NSString).deletingLastPathComponent

        // 1. 同目录内无需移动
        guard srcDir != normalizedTarget else { return false }
        // 2. 目标就是自身：无效
        guard normalizedSource != normalizedTarget else { return false }
        // 3. 不能将文件/文件夹移入自身或其子目录下
        guard !normalizedTarget.hasPrefix(normalizedSource + "/") else { return false }
        // 4. 源路径必须存在
        return FileManager.default.fileExists(atPath: normalizedSource)
    }

    guard !validSources.isEmpty else {
        FileTreeModel.isDraggingFromTree = false
        return
    }

    let fm = FileManager.default
    var conflictNames: [String] = []
    for srcPath in validSources {
        let itemName = (srcPath as NSString).lastPathComponent
        let destPath = (normalizedTarget as NSString).appendingPathComponent(itemName)
        if srcPath != destPath, fm.fileExists(atPath: destPath) {
            conflictNames.append(itemName)
        }
    }

    var shouldOverwrite = false
    if !conflictNames.isEmpty {
        let conflictAlert = NSAlert()
        if conflictNames.count == 1 {
            conflictAlert.messageText = L10n.format(
                "An item named “%@” already exists in this location.",
                conflictNames[0]
            )
            conflictAlert.informativeText = L10n.t(
                "Do you want to replace it with the one you're moving?"
            )
        } else {
            conflictAlert.messageText = L10n.format(
                "%d items already exist in this location.",
                conflictNames.count
            )
            let preview = conflictNames.prefix(8).joined(separator: "\n")
            let more = conflictNames.count > 8 ? "\n\u{2026}" : ""
            conflictAlert.informativeText =
                "\(preview)\(more)\n\n"
                + L10n.format(
                    "Do you want to replace the %d conflicting items?",
                    conflictNames.count
                )
        }
        conflictAlert.alertStyle = .warning
        conflictAlert.addButton(withTitle: L10n.t("Replace"))
        conflictAlert.addButton(withTitle: L10n.t("Cancel"))
        if conflictAlert.runModal() != .alertFirstButtonReturn {
            FileTreeModel.isDraggingFromTree = false
            return
        }
        shouldOverwrite = true
    }

    let targetDirName = (normalizedTarget as NSString).lastPathComponent

    let alert = NSAlert()
    if validSources.count == 1 {
        let srcName = (validSources[0] as NSString).lastPathComponent
        alert.messageText = L10n.format(
            "Are you sure you want to move “%@” into “%@”?",
            srcName,
            targetDirName
        )
        alert.informativeText = L10n.t(
            "This operation will move the selected item to the new location."
        )
    } else {
        alert.messageText = L10n.format(
            "Are you sure you want to move %d items into “%@”?",
            validSources.count,
            targetDirName
        )
        alert.informativeText = L10n.t(
            "This operation will move the selected items to the new location."
        )
    }
    alert.alertStyle = .warning
    alert.addButton(withTitle: L10n.t("Move"))
    alert.addButton(withTitle: L10n.t("Cancel"))

    let response = alert.runModal()
    if response == .alertFirstButtonReturn, model.rootPath == rootAtDrop {
        model.moveItems(paths: validSources, into: normalizedTarget, overwrite: shouldOverwrite, onRename: onRename)
    }
    FileTreeModel.isDraggingFromTree = false
}

extension GitStatusModel.FileDecoration {
    var badge: String {
        switch self {
        case .modified: "M"
        case .added: "A"
        case .untracked: "U"
        case .deleted: "D"
        case .renamed: "R"
        case .copied: "C"
        case .conflict: "!"
        case .ignored: "I"
        }
    }

    var accessibilityName: String {
        switch self {
        case .modified: L10n.t("Modified")
        case .added: L10n.t("Added")
        case .untracked: L10n.t("Untracked")
        case .deleted: L10n.t("Deleted")
        case .renamed: L10n.t("Renamed")
        case .copied: L10n.t("Copied")
        case .conflict: L10n.t("Conflict")
        case .ignored: L10n.t("Ignored")
        }
    }
}
