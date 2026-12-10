import AppKit

/// 编辑器和滚动视图长期保留；初次得到真实尺寸时恢复位置。
final class HexEditorHostView: NSView {
    let scroll = PreferredScrollerScrollView()
    let editor: HexEditorNSView
    private let file: FileTab
    private let restorationState: EditorState
    private var didRestore = false
    private var scrollObserver: NSObjectProtocol?
    init(file: FileTab, palette: EditorPalette) {
        self.file = file
        restorationState = file.editorState
        editor = HexEditorNSView(file: file, palette: palette)
        super.init(frame: .zero)
        scroll.wantsLayer = true
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets()
        scroll.clipsToBounds = true
        scroll.documentView = editor
        editor.restore(state: restorationState)
        scroll.contentView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.file.hexEditorOwner === self.editor else { return }
                let clip = self.scroll.contentView
                self.file.editorState.scrollX = clip.bounds.origin.x
                self.file.editorState.scrollY = clip.bounds.origin.y
                self.editor.syncDocumentWidth(to: clip.bounds.width)
            }
        }
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) } }
    func configure(palette: EditorPalette, actions: PaneContentActions) {
        editor.onFocused = actions.onFocused
        editor.splitTarget.onSplit = actions.onSplit
        editor.splitTarget.onNewBrowserTab = actions.onNewBrowserTab
        editor.splitTarget.onNewBrowserPane = actions.onNewBrowserPane
        if editor.palette != palette { editor.palette = palette }
        // 语言切换也会改变列标题，需刷新原生绘制内容。
        editor.needsDisplay = true
    }
    override func layout() {
        super.layout()
        scroll.frame = bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        editor.syncDocumentWidth(to: scroll.contentView.bounds.width)
        guard !didRestore else { return }
        didRestore = true
        scroll.layoutSubtreeIfNeeded()
        if restorationState.scrollX != nil || restorationState.scrollY != nil {
            scroll.contentView.setBoundsOrigin(NSPoint(x: restorationState.scrollX ?? 0, y: restorationState.scrollY ?? 0))
            scroll.reflectScrolledClipView(scroll.contentView)
        } else { editor.scrollCursorIntoViewOnMount() }
    }
    func focus() { window?.makeFirstResponder(editor) }
    func setActive(_ active: Bool) {
        if active {
            file.editorView = scroll
            editor.activateCallbacks()
            if didRestore {
                file.editorState.scrollX = scroll.contentView.bounds.origin.x
                file.editorState.scrollY = scroll.contentView.bounds.origin.y
            }
        }
        else { editor.detachCallbacks() }
    }
}
