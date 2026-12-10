import AppKit
import STTextView

/// 持久的源码编辑器宿主；原生 pane 与过渡适配共用同一实现。
final class SourceEditorHostView: NSView {
    let scrollView = RestorableScrollView()
    let textView = FocusReportingTextView()
    private let file: FileTab
    private let coordinator: Coordinator
    private var onFocused: () -> Void = {}
    var onFormatDocument: (() -> Void)?
    private var visible = true
    private var focused = false
    private var active = false
    private var focusGeneration = 0

    init(file: FileTab, font: NSFont, palette: EditorPalette,
         syntaxTheme: SyntaxHighlighting.ThemeConfiguration, wrapLines: Bool) {
        self.file = file
        coordinator = Coordinator(file: file)
        super.init(frame: .zero)
        addSubview(scrollView)
        scrollView.wantsLayer = true
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.horizontalScrollElasticity = .none
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets()
        scrollView.clipsToBounds = true
        scrollView.documentView = textView
        textView.showsLineNumbers = true
        textView.highlightSelectedLine = true
        textView.isIncrementalSearchingEnabled = true
        configure(font: font, palette: palette, syntaxTheme: syntaxTheme, wrapLines: wrapLines)
        textView.text = file.text
        let state = file.editorState
        if let location = state.selectionLocation {
            let limit = file.text.utf16.count
            let start = min(max(0, location), limit)
            textView.textSelection = NSRange(location: start, length: min(max(0, state.selectionLength ?? 0), limit - start))
        }
        coordinator.attach(textView: textView, scrollView: scrollView)
        if let plugin = SyntaxHighlighting.plugin(for: file.path, theme: syntaxTheme.theme,
            onCoordinatorReady: { [weak coordinator] in coordinator?.attachSyntaxHighlighter($0) }) {
            textView.addPlugin(plugin)
        }
        if state.scrollX != nil || state.scrollY != nil {
            scrollView.restoreOnFirstLayout = { [weak scrollView, weak textView] in
                guard let scrollView, let textView else { return }
                // 先消耗设置初始文本产生的滚动选区动作，再恢复用户的视口。
                textView.needsLayout = true
                textView.layoutSubtreeIfNeeded()
                let clip = scrollView.contentView
                clip.setBoundsOrigin(NSPoint(x: state.scrollX ?? 0, y: state.scrollY ?? 0))
                scrollView.reflectScrolledClipView(clip)
                textView.needsLayout = true
            }
        }
        scrollView.onFirstVisibleLayout = { [weak coordinator, weak textView] in
            coordinator?.noteEditorBecameVisible()
            if state.scrollX == nil && state.scrollY == nil { textView?.centerSelectionInVisibleArea(nil) }
        }
        textView.onFormatDocument = { [weak self] in
            guard let self, active, coordinator.ownsFile, let onFormatDocument else { return false }
            onFormatDocument()
            return true
        }
        textView.onBecomeFirstResponder = { [weak self] in
            guard let self, active else { return }
            coordinator.activate()
            focused = true
            onFocused()
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(font: NSFont, palette: EditorPalette,
                   syntaxTheme: SyntaxHighlighting.ThemeConfiguration, wrapLines: Bool,
                   onFocused: @escaping () -> Void = {},
                   onSplit: @escaping (PaneDropEdge) -> Void = { _ in },
                   onNewBrowserTab: @escaping (String?) -> Void = { _ in },
                   onNewBrowserPane: @escaping (String?) -> Void = { _ in }) {
        self.onFocused = onFocused
        textView.splitTarget.onSplit = onSplit
        textView.splitTarget.onNewBrowserTab = onNewBrowserTab
        textView.splitTarget.onNewBrowserPane = onNewBrowserPane
        textView.markdownFilePath = file.isMarkdownFile ? file.path : nil
        // 字体和颜色修改会使整篇文档重新排版，只在值变化时写入。
        if textView.font != font { textView.font = font }
        if textView.textColor != palette.text { textView.textColor = palette.text }
        if textView.backgroundColor != palette.background { textView.backgroundColor = palette.background }
        if scrollView.backgroundColor != palette.background { scrollView.backgroundColor = palette.background }
        scrollView.drawsBackground = AppSettings.shared.terminalBackgroundOpacity == 1
        textView.insertionPointColor = palette.insertionPoint
        textView.selectedLineHighlightColor = palette.lineHighlight
        textView.isHorizontallyResizable = !wrapLines
        textView.gutterView?.textColor = palette.gutterText
        textView.gutterView?.selectedLineTextColor = palette.text
        coordinator.updateSyntaxTheme(syntaxTheme)
    }
    func setFocused(_ focused: Bool, requestFocus: Bool = true) {
        let becameFocused = focused && !self.focused
        self.focused = focused
        if !focused { focusGeneration += 1 }
        if active && focused { coordinator.activate() }
        if becameFocused && requestFocus { queueFocus() }
    }
    func setVisible(_ visible: Bool) { self.visible = visible; updateActivity() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateActivity() }
    override func viewDidHide() { super.viewDidHide(); updateActivity() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateActivity() }
    private func updateActivity() {
        let next = visible && window != nil && !isHiddenOrHasHiddenAncestor
        guard active != next else { return }
        active = next
        if next {
            if focused || file.textEditorOwner == nil { coordinator.activate() }
            if focused { queueFocus() }
        } else {
            focusGeneration += 1
            if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: self) {
                commitMarkedText()
                window?.makeFirstResponder(nil)
            }
            coordinator.deactivate()
        }
    }
    /// STTextView.unmarkText 会移除临时字串；失焦时须通过正常插入提交一次。
    func commitMarkedText() {
        guard textView.hasMarkedText() else { return }
        let range = textView.markedRange()
        guard let marked = textView.attributedSubstring(forProposedRange: range, actualRange: nil)?.string else { return }
        textView.insertText(marked, replacementRange: NSRange(location: range.location, length: 0))
    }
    private func queueFocus() {
        focusGeneration += 1
        let generation = focusGeneration
        Task { @MainActor [weak self] in
            guard let self, active, focused, generation == focusGeneration else { return }
            // 查找栏也属于宿主，模型刷新不夺走它的输入焦点。
            if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: self) { return }
            coordinator.activate()
            window?.makeFirstResponder(textView)
        }
    }
    override func layout() { super.layout(); scrollView.frame = bounds }

    @MainActor
    final class Coordinator: NSObject, STTextViewDelegate {
        private let file: FileTab
        private weak var textView: STTextView?
        private weak var scrollView: NSScrollView?
        private weak var syntaxHighlighter: SyntaxHighlightCoordinator?
        private var syntaxThemeKey: String?
        private var syntaxConfiguration: SyntaxHighlighting.ThemeConfiguration?
        private var scrollObserver: (any NSObjectProtocol)?
        private var lineStarts: [Int] = [0]
        private var lineStartsRevision: UInt64 = .max
        private var lastEmittedMarkdownLine: Double = -1
        private var syncing = false
        var ownsFile: Bool { file.textEditorOwner === self }

        init(file: FileTab) {
            self.file = file
        }

        func attach(textView: STTextView, scrollView: NSScrollView) {
            self.textView = textView
            self.scrollView = scrollView
            textView.textDelegate = self
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self, weak scrollView] _ in
                MainActor.assumeIsolated {
                    guard let self, self.ownsFile, let clipView = scrollView?.contentView else { return }
                    self.file.editorState.scrollX = clipView.bounds.origin.x
                    self.file.editorState.scrollY = clipView.bounds.origin.y
                    self.emitVisibleMarkdownLine(force: false)
                }
            }
        }

        func activate() {
            if ownsFile { reloadTextFromFile(); return }
            file.textEditorOwner = self
            file.editorView = scrollView
            file.onReloadEditorText = { [weak self] in
                self?.reloadTextFromFile()
            }
            file.onJumpToSelection = { [weak self] range in
                self?.jumpToSelection(range)
            }
            file.onMarkdownScrollToEditor = { [weak self] line in
                self?.scrollToMarkdownLine(line)
            }
            file.emitMarkdownEditorVisibleLine = { [weak self] in
                self?.emitVisibleMarkdownLine(force: true)
            }
            reloadTextFromFile()
        }

        func deactivate() {
            guard ownsFile else { return }
            file.textEditorOwner = nil
            if file.editorView === scrollView { file.editorView = nil }
            file.onReloadEditorText = nil
            file.onJumpToSelection = nil
            file.onMarkdownScrollToEditor = nil
            file.emitMarkdownEditorVisibleLine = nil
        }

        func attachSyntaxHighlighter(_ coordinator: SyntaxHighlightCoordinator) {
            syntaxHighlighter = coordinator
            if let syntaxConfiguration { coordinator.update(theme: syntaxConfiguration.theme) }
        }

        func noteEditorBecameVisible() {
            syntaxHighlighter?.refreshVisibleHighlighting()
        }

        func updateSyntaxTheme(_ configuration: SyntaxHighlighting.ThemeConfiguration) {
            guard syntaxThemeKey != configuration.key else { return }
            syntaxThemeKey = configuration.key
            syntaxConfiguration = configuration
            syntaxHighlighter?.update(theme: configuration.theme)
        }

        deinit {
            if let scrollObserver {
                NotificationCenter.default.removeObserver(scrollObserver)
            }
        }

        func textViewDidChangeText(_ notification: Notification) {
            guard ownsFile, !syncing, let textView else { return }
            let newText = textView.text ?? ""
            guard newText != file.text else { return }
            file.text = newText
            file.refreshDirtyState()
            file.noteTextChanged()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard ownsFile, !syncing, let textView else { return }
            let selection = textView.textSelection
            file.editorState.selectionLocation = selection.location
            file.editorState.selectionLength = selection.length
            file.updateSelectionSummary(selection)
        }

        /// 格式化工具改写磁盘文件后，将模型中新读入的文本立即同步到已挂载的视图，
        /// 并尽可能恢复原光标或选区。格式化会改变文本长度，因此范围需安全截断。
        private func reloadTextFromFile() {
            guard ownsFile, let textView, textView.text != file.text else { return }
            syncing = true
            defer { syncing = false }
            let state = file.editorState
            if textView.hasMarkedText() { textView.unmarkText() }
            textView.text = file.text
            let textLength = (file.text as NSString).length
            let location = min(max(0, state.selectionLocation ?? 0), textLength)
            let length = min(max(0, state.selectionLength ?? 0), textLength - location)
            let selection = NSRange(location: location, length: length)
            textView.textSelection = selection
            file.editorState.selectionLocation = selection.location
            file.editorState.selectionLength = selection.length
            textView.undoManager?.removeAllActions()
            file.updateSelectionSummary(selection)
            textView.needsLayout = true
        }

        /// 跳转并选中指定 range 范围，同时尽可能将其滚动至屏幕/视口垂直中心
        private func jumpToSelection(_ range: NSRange) {
            guard ownsFile, !syncing, let textView else { return }
            let textLength = (file.text as NSString).length
            let location = min(max(0, range.location), textLength)
            let length = min(max(0, range.length), textLength - location)
            let targetRange = NSRange(location: location, length: length)

            textView.textSelection = targetRange
            file.editorState.selectionLocation = targetRange.location
            file.editorState.selectionLength = targetRange.length
            file.updateSelectionSummary(targetRange)

            textView.scrollRangeToVisible(targetRange)
            textView.centerSelectionInVisibleArea(nil)
            textView.needsLayout = true

            // 异步在下一帧 layout 沉淀后二次确认居中
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, self.ownsFile, let textView, textView.textSelection == targetRange else { return }
                textView.scrollRangeToVisible(targetRange)
                textView.centerSelectionInVisibleArea(nil)
            }
        }

        private func currentLineStarts() -> [Int] {
            if lineStartsRevision != file.textRevision {
                lineStarts = MarkdownSourceLine.starts(in: file.text)
                lineStartsRevision = file.textRevision
            }
            return lineStarts
        }

        private func emitVisibleMarkdownLine(force: Bool) {
            guard ownsFile, file.isMarkdownFile, let textView else { return }
            if !force, file.isMarkdownScrollEchoSuppressed { return }
            let line = visibleMarkdownLine(in: textView)
            if !force, abs(line - lastEmittedMarkdownLine) < 0.08 { return }
            lastEmittedMarkdownLine = line
            file.onMarkdownScrollToPreview?(line)
        }

        /// 视口顶部对应的源码行（1-based，含行内小数），供预览按块插值而不是跟像素。
        private func visibleMarkdownLine(in textView: STTextView) -> Double {
            let starts = currentLineStarts()
            if let scrollView,
               let document = scrollView.documentView
            {
                let clip = scrollView.contentView.bounds
                let maxY = document.frame.height
                if maxY > clip.height, clip.maxY >= maxY - 2 {
                    return Double(starts.count)
                }
            }
            let y = textView.visibleRect.minY
            let layout = textView.textLayoutManager
            let point = CGPoint(x: max(textView.visibleRect.midX, 1), y: y + 0.5)
            guard let fragment = layout.textLayoutFragment(for: point) else {
                return 1
            }
            var location = fragment.rangeInElement.location
            var lineY = fragment.layoutFragmentFrame.minY
            var lineHeight = max(fragment.layoutFragmentFrame.height, 1)
            for lineFragment in fragment.textLineFragments {
                let top = fragment.layoutFragmentFrame.minY + lineFragment.typographicBounds.minY
                let height = max(lineFragment.typographicBounds.height, 1)
                if y + 0.5 < top { break }
                lineY = top
                lineHeight = height
                if let mapped = layout.location(
                    fragment.rangeInElement.location,
                    offsetBy: lineFragment.characterRange.location
                ) {
                    location = mapped
                }
                if y + 0.5 < top + height { break }
            }
            let offset = layout.offset(from: layout.documentRange.location, to: location)
            let line = MarkdownSourceLine.line(forUTF16Offset: offset, starts: starts)
            let fraction = min(max((y - lineY) / lineHeight, 0), 0.99)
            return Double(line) + Double(fraction)
        }

        private func scrollToMarkdownLine(_ line: Double) {
            guard ownsFile, let textView, let scrollView else { return }
            file.beginMarkdownScrollEchoSuppression()
            let starts = currentLineStarts()
            let whole = max(1, Int(line.rounded(.down)))
            let fraction = min(max(line - Double(whole), 0), 0.99)
            let length = (file.text as NSString).length
            let offset = min(MarkdownSourceLine.utf16Offset(ofLine: whole, starts: starts), length)
            textView.scrollRangeToVisible(NSRange(location: offset, length: 0))

            let layout = textView.textLayoutManager
            guard let location = layout.location(
                layout.documentRange.location,
                offsetBy: offset
            ) else { return }
            let range = NSTextRange(location: location)
            layout.ensureLayout(for: range)
            var targetY: CGFloat?
            layout.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
                targetY = frame.minY + frame.height * CGFloat(fraction)
                return false
            }
            guard let targetY else { return }
            let clip = scrollView.contentView
            let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
            var origin = clip.bounds.origin
            origin.y = min(max(targetY, 0), maxY)
            clip.setBoundsOrigin(origin)
            scrollView.reflectScrolledClipView(clip)
        }
    }
}

/// STTextView that reports when it takes first-responder status (a click, or a
/// programmatic focus), so the owning pane can mark itself focused in the model,
/// and appends pane-split items to its context menu.
final class FocusReportingTextView: STTextView {
    var onBecomeFirstResponder: (() -> Void)?
    var onFormatDocument: (() -> Bool)?
    /// Owns the split context-menu items, kept off the text view so its own
    /// menu validation doesn't disable them.
    let splitTarget = SplitMenuTarget()
    /// Markdown 源文件路径：非 nil 时启用图片粘贴 / 拖入（写入同级 assets/）。
    var markdownFilePath: String? {
        didSet {
            if markdownFilePath != nil {
                registerForDraggedTypes(Self.markdownImageDragTypes)
            }
        }
    }

    private static let markdownImageDragTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        .png,
        .tiff,
        NSPasteboard.PasteboardType("NSFilenamesPboardType"),
        NSPasteboard.PasteboardType("public.file-url"),
    ]

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onBecomeFirstResponder?() }
        return became
    }

    /// 源码编辑器复制只写纯文本：文档里的字体/颜色是编辑器自己的持久属性，
    /// 带 `.rtf` 复制出去会在富文本应用（Notes、Xcode、浏览器等）里粘贴出
    /// 异常的字体和颜色。`cut` 经由 `copy(_:)` 动态派发，同样生效。
    override func copy(_ sender: Any?) {
        _ = writeSelection(to: NSPasteboard.general, types: [.string])
    }

    /// 只接受纯文本：外部富文本的字体/颜色混入源码文档后，会污染该处
    /// 的 typing attributes（光标停在那里输入的文字带异常样式），并随
    /// 再次复制继续扩散。Markdown 编辑额外拦截图片粘贴，落到 assets/。
    override func paste(_ sender: Any?) {
        if insertMarkdownImages(from: NSPasteboard.general) { return }
        _ = readSelection(from: NSPasteboard.general, type: .string)
    }

    /// 剪贴板只有图片、没有文本时系统 Paste 菜单会禁用 ⌘V；在此拦截以便粘贴到 assets/。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == [.command, .option], event.charactersIgnoringModifiers?.lowercased() == "p",
           window?.firstResponder === self, onFormatDocument?() == true {
            return true
        }
        if markdownFilePath != nil,
           flags == .command,
           event.charactersIgnoringModifiers?.lowercased() == "v",
           MarkdownImageInsert.canAccept(NSPasteboard.general)
        {
            paste(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if markdownFilePath != nil, MarkdownImageInsert.canAccept(sender.draggingPasteboard) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingUpdated(sender)
        if markdownFilePath != nil, MarkdownImageInsert.canAccept(sender.draggingPasteboard) {
            return .copy
        }
        return operation
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if insertMarkdownImages(from: sender.draggingPasteboard) {
            return true
        }
        if markdownFilePath != nil, MarkdownImageInsert.canAccept(sender.draggingPasteboard) {
            NSSound.beep()
            return true
        }
        return super.performDragOperation(sender)
    }

    @discardableResult
    private func insertMarkdownImages(from pasteboard: NSPasteboard) -> Bool {
        guard let path = markdownFilePath,
              MarkdownImageInsert.canAccept(pasteboard)
        else { return false }
        guard let snippet = MarkdownImageInsert.snippet(
            from: pasteboard,
            markdownPath: path
        ) else {
            NSSound.beep()
            return true
        }
        insertText(snippet, replacementRange: NSRange(location: NSNotFound, length: 0))
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        menu.addItem(.separator())
        for item in splitTarget.browserMenuItems() { menu.addItem(item) }
        menu.addItem(.separator())
        for item in splitTarget.menuItems() { menu.addItem(item) }
        L10n.localizeMenu(menu)
        return menu
    }
}

/// NSScrollView that runs a one-shot restoration during its first real layout
/// pass — before the first paint — so a restored file opens already scrolled to
/// its saved position instead of visibly jumping there afterward.
final class RestorableScrollView: PreferredScrollerScrollView {
    var restoreOnFirstLayout: (() -> Void)?
    /// Fires once the scroll view has a non-empty frame, after any saved
    /// scroll offset has been applied.
    var onFirstVisibleLayout: (() -> Void)?
    private var lastViewportSize: NSSize = .zero
    private var geometryUpdateScheduled = false

    /// Temporary: set KERO_SCROLLER_DEBUG=1 to trace scroller geometry.
    private func logScroller(_ tag: String) {
        guard ProcessInfo.processInfo.environment["KERO_SCROLLER_DEBUG"] != nil else { return }
        guard let scroller = verticalScroller else { print("[scroller] \(tag) none"); return }
        let scrollerInWindow = scroller.convert(scroller.bounds, to: nil)
        let selfInWindow = convert(bounds, to: nil)
        print("""
        [scroller] \(tag) \
        sv.w=\(Int(bounds.width)) sv.inWindow.x=\(Int(selfInWindow.minX))..\(Int(selfInWindow.maxX)) \
        clip.w=\(Int(contentView.bounds.width)) doc.w=\(Int(documentView?.frame.width ?? -1)) \
        scroller.frame=\(Int(scroller.frame.minX)),w=\(Int(scroller.frame.width)) \
        scroller.inWindow.x=\(Int(scrollerInWindow.minX)) hidden=\(scroller.isHidden) \
        super=\(scroller.superview.map { String(describing: type(of: $0)) } ?? "nil")
        """)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            scheduleEditorGeometryUpdate()
        }
    }

    override func layout() {
        super.layout()
        let viewportSize = contentView.bounds.size
        if viewportSize != lastViewportSize {
            lastViewportSize = viewportSize
            // Place overlay knobs on the new edges *before* restoring the
            // saved scroll offset, which would otherwise flash them at the
            // previous size — most visibly the horizontal bar jumping off
            // the bottom after a tab switch.
            tile()
            scheduleEditorGeometryUpdate()
        }
        logScroller("layout")
        if window != nil, bounds.width > 0, bounds.height > 0 {
            if let restore = restoreOnFirstLayout {
                restoreOnFirstLayout = nil
                restore()
            }
            if let firstVisible = onFirstVisibleLayout {
                onFirstVisibleLayout = nil
                firstVisible()
            }
        }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        scheduleEditorGeometryUpdate()
    }

    /// STTextView's document view can inherit the viewport's width while the
    /// window is resizing. Re-run its content sizing after AppKit finishes the
    /// scroll-view layout, then clamp the old offset to the new scroll range
    /// and refresh the scroller thumb/proportion.
    private func scheduleEditorGeometryUpdate() {
        guard !geometryUpdateScheduled else { return }
        geometryUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.geometryUpdateScheduled = false
            guard let textView = self.documentView as? STTextView else { return }

            textView.needsLayout = true
            textView.layoutSubtreeIfNeeded()

            // Re-place the scrollers against the new width. An overlay scroller
            // that was faded out when the viewport changed keeps the frame it
            // had, so it comes back at the editor's *old* trailing edge — most
            // visibly after ⇧⌘B closes the right panel, where it reappears
            // mid-document with text running past it.
            self.tile()

            let clipView = self.contentView
            let constrainedBounds = clipView.constrainBoundsRect(clipView.bounds)
            if constrainedBounds.origin != clipView.bounds.origin {
                clipView.setBoundsOrigin(constrainedBounds.origin)
            }
            self.reflectScrolledClipView(clipView)
        }
    }
}
