import AppKit
import Combine
import STTextView

/// 普通源码文件直接挂载 AppKit 编辑器、提示和底栏。
final class TextFilePaneView: NSView, PaneContentSurface {
    var surfaceView: NSView { self }
    override var isFlipped: Bool { true }
    let host: SourceEditorHostView
    let status: NativeTextStatusBar
    let svgPreview: SVGPreviewPaneView?
    let previewSplit: FilePreviewSplitHandle?
    private let preferences: UserDefaults
    private var splitFraction: CGFloat = 0.5
    private let conflict: NativeFileNoticeView
    private let error: NativeFileNoticeView
    private let file: FileTab
    private var actions = PaneContentActions()
    private var focused = false
    private var paneVisible = true
    private var active = false
    private var pendingStatus = false
    private var pendingAppearance = false
    private var subscriptions = Set<AnyCancellable>()

    init(file: FileTab, svgPreview: Bool = false, preferences: UserDefaults = .standard) {
        self.file = file
        self.preferences = preferences
        self.svgPreview = svgPreview ? SVGPreviewPaneView(file: file, preferences: preferences) : nil
        previewSplit = svgPreview ? FilePreviewSplitHandle() : nil
        let settings = AppSettings.shared
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let theme = dark ? settings.editorThemeDark : settings.editorThemeLight
        host = SourceEditorHostView(file: file, font: TerminalFont.current(), palette: .theme(themeName: theme, dark: dark), syntaxTheme: SyntaxHighlighting.theme(themeName: theme, dark: dark), wrapLines: settings.wrapLines)
        status = NativeTextStatusBar(file: file)
        conflict = NativeFileNoticeView(file: file)
        error = NativeFileNoticeView(file: file)
        super.init(frame: .zero)
        wantsLayer = true
        for child in [conflict, error, host, status] { addSubview(child) }
        if let svgPreview = self.svgPreview { addSubview(svgPreview) }
        if let previewSplit { addSubview(previewSplit) }
        self.svgPreview?.onFocused = { [weak self] in self?.claimFocus(preferEditor: false) }
        previewSplit?.onFocused = { [weak self] in self?.claimFocus(preferEditor: false) }
        previewSplit?.onChange = { [weak self] value, commit in
            guard let self, active else { return }
            splitFraction = value
            previewSplit?.fraction = value
            needsLayout = true
            layoutSubtreeIfNeeded()
            if commit { preferences.set(Double(value), forKey: "svgSplitFraction") }
        }
        if svgPreview {
            loadSplitFraction()
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: preferences)
                .sink { [weak self] _ in
                    Task { @MainActor [weak self] in self?.loadSplitFraction() }
                }.store(in: &subscriptions)
        }
        status.onFocused = { [weak self] in self?.claimFocus() }
        status.onWrapChanged = { [weak self] in self?.refreshAppearance() }
        host.onFormatDocument = { [weak status] in status?.formatFirst() }
        for notice in [conflict, error] { notice.onFocused = { [weak self] in self?.claimFocus() } }
        for publisher in [file.objectWillChange.eraseToAnyPublisher(), ScriptRunner.shared.objectWillChange.eraseToAnyPublisher(), L10n.shared.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in self?.scheduleStatus() }.store(in: &subscriptions)
        }
        for publisher in [Theme.changes.objectWillChange.eraseToAnyPublisher(), settings.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in self?.scheduleAppearance() }.store(in: &subscriptions)
        }
        refreshAppearance()
        refreshStatus()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {
        self.actions = actions
        if focused && !isFocused { host.commitMarkedText(); file.saveOnEditorFocusLost() }
        focused = isFocused
        configureHost()
        host.setFocused(isFocused)
    }
    private func claimFocus(preferEditor: Bool = true) {
        guard active else { return }
        focused = true
        host.setFocused(true, requestFocus: preferEditor)
        actions.onFocused()
    }
    func setVisible(_ visible: Bool) { paneVisible = visible; updateActivity() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateActivity() }
    override func viewDidHide() { super.viewDidHide(); updateActivity() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateActivity() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshAppearance() }
    private func updateActivity() {
        let next = paneVisible && window != nil && !isHiddenOrHasHiddenAncestor
        guard next != active else { return }
        active = next
        host.setVisible(next)
        status.setActive(next)
        svgPreview?.setVisible(next)
        if next { refreshAppearance(); refreshStatus(); host.setFocused(focused) }
        else { file.saveOnEditorFocusLost() }
    }
    private func configureHost() {
        let settings = AppSettings.shared
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let theme = dark ? settings.editorThemeDark : settings.editorThemeLight
        host.configure(font: TerminalFont.current(), palette: .theme(themeName: theme, dark: dark), syntaxTheme: SyntaxHighlighting.theme(themeName: theme, dark: dark), wrapLines: settings.wrapLines,
            onFocused: { [weak self] in self?.claimFocus() }, onSplit: actions.onSplit,
            onNewBrowserTab: actions.onNewBrowserTab, onNewBrowserPane: actions.onNewBrowserPane)
    }
    private func refreshAppearance() {
        configureHost()
        layer?.backgroundColor = host.textView.backgroundColor?.cgColor
        refreshStatus()
    }
    private func refreshStatus() {
        status.refresh()
        status.isHidden = !AppSettings.shared.showEditorStatusBar
        conflict.isHidden = !file.hasExternalConflict
        error.isHidden = file.saveError == nil
        conflict.configure(conflict: true)
        error.configure(conflict: false, error: file.saveError)
        needsLayout = true
    }
    private func scheduleStatus() {
        guard !pendingStatus else { return }
        pendingStatus = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pendingStatus = false
            if active { refreshStatus() }
        }
    }
    private func scheduleAppearance() {
        guard !pendingAppearance else { return }
        pendingAppearance = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pendingAppearance = false
            if active { refreshAppearance() }
        }
    }
    private func loadSplitFraction() {
        guard previewSplit?.isDragging != true else { return }
        let stored = preferences.object(forKey: "svgSplitFraction") as? Double ?? 0.5
        let value = stored.isFinite ? min(max(stored, 0.15), 0.85) : 0.5
        splitFraction = value
        previewSplit?.fraction = value
        needsLayout = true
    }
    override func layout() {
        super.layout()
        var top: CGFloat = 0
        for notice in [conflict, error] where !notice.isHidden {
            notice.frame = NSRect(x: 0, y: top, width: bounds.width, height: 32)
            top += 32
        }
        let footer: CGFloat = status.isHidden ? 0 : 24
        let contentHeight = max(0, bounds.height - top - footer)
        if let svgPreview, let previewSplit {
            let divider = min(7, contentHeight)
            let available = max(0, contentHeight - divider)
            let minimum = min(60, available / 2)
            let editorHeight = min(max(available * splitFraction, minimum), available - minimum)
            host.frame = NSRect(x: 0, y: top, width: bounds.width, height: editorHeight)
            previewSplit.frame = NSRect(x: 0, y: top + editorHeight, width: bounds.width, height: divider)
            previewSplit.availableLength = available
            previewSplit.fraction = splitFraction
            svgPreview.frame = NSRect(x: 0, y: previewSplit.frame.maxY, width: bounds.width, height: max(0, available - editorHeight))
        } else {
            host.frame = NSRect(x: 0, y: top, width: bounds.width, height: contentHeight)
        }
        status.frame = NSRect(x: 0, y: max(top, bounds.height - footer), width: bounds.width, height: footer)
    }
}
