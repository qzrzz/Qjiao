import AppKit
import Combine

/// 十六进制 pane 的工具条、编辑器、提示与状态栏均由 AppKit 长期持有。
final class HexFilePaneView: NSView, PaneContentSurface {
    var surfaceView: NSView { self }
    override var isFlipped: Bool { true }
    let toolbar: HexEditorToolbar
    let host: HexEditorHostView
    private let status: NativeHexStatusBar
    private let conflict: NativeFileNoticeView
    private let error: NativeFileNoticeView
    private let file: FileTab
    private var subscriptions = Set<AnyCancellable>()
    private var actions = PaneContentActions()
    private var focused = false
    private var paneVisible = true
    private var active = false
    private var pendingRender = false
    private var focusGeneration = 0
    private var lastDataCount: Int
    init(file: FileTab) {
        self.file = file
        lastDataCount = file.hexData.count
        toolbar = HexEditorToolbar(file: file)
        status = NativeHexStatusBar(file: file)
        conflict = NativeFileNoticeView(file: file)
        error = NativeFileNoticeView(file: file)
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        host = HexEditorHostView(file: file, palette: .theme(themeName: dark ? AppSettings.shared.editorThemeDark : AppSettings.shared.editorThemeLight, dark: dark))
        super.init(frame: .zero)
        wantsLayer = true
        for child in [conflict, error, toolbar, host, status] { addSubview(child) }
        toolbar.onHeightChanged = { [weak self] in
            guard let self else { return }
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        toolbar.onFocused = { [weak self] in self?.claimFocus() }
        toolbar.onFocusEditor = { [weak self] in self?.queueFocus(force: true) }
        status.onFocused = { [weak self] in self?.claimFocus() }
        for notice in [conflict, error] { notice.onFocused = { [weak self] in self?.claimFocus() } }
        for publisher in [file.objectWillChange.eraseToAnyPublisher(), Theme.changes.objectWillChange.eraseToAnyPublisher(), AppSettings.shared.objectWillChange.eraseToAnyPublisher(), L10n.shared.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in self?.scheduleRender() }.store(in: &subscriptions)
        }
        file.hexDataDidChange.sink { [weak self] in
            guard let self else { return }
            // 无查询且长度未变时，编辑区自行绘制；工具条无需随每个 nibble 刷新。
            if !file.hexFindQuery.isEmpty || file.hexData.count != lastDataCount { scheduleRender() }
        }.store(in: &subscriptions)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {
        self.actions = actions
        let shouldFocus = isFocused && !focused
        if !isFocused { focusGeneration += 1 }
        if focused && !isFocused { file.saveOnEditorFocusLost() }
        focused = isFocused
        refresh()
        if shouldFocus && !toolbar.ownsFocus { queueFocus() }
    }
    func setVisible(_ visible: Bool) { paneVisible = visible; updateActivity() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateActivity() }
    override func viewDidHide() { super.viewDidHide(); updateActivity() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateActivity() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }
    private func updateActivity() {
        let next = paneVisible && window != nil && !isHiddenOrHasHiddenAncestor
        guard next != active else { return }
        if !next, let responder = window?.firstResponder as? NSView, responder.isDescendant(of: self) { window?.makeFirstResponder(nil) }
        active = next
        let claim = focused || file.hexFindOwner == nil
        toolbar.setActive(next, claimOwnership: claim)
        if !next || claim { host.setActive(next) }
        if next {
            refresh()
            if focused && !toolbar.ownsFocus { queueFocus() }
        } else {
            focusGeneration += 1
            file.saveOnEditorFocusLost()
        }
    }
    private func claimFocus() {
        guard active else { return }
        focused = true
        host.setActive(true)
        toolbar.setActive(true)
        actions.onFocused()
        if let responder = window?.firstResponder as? NSView, !responder.isDescendant(of: self) { queueFocus() }
    }
    private func queueFocus(force: Bool = false) {
        focusGeneration += 1
        let expected = focusGeneration
        Task { @MainActor [weak self] in
            guard let self, active, focused, expected == focusGeneration, force || !toolbar.ownsFocus else { return }
            host.setActive(true)
            toolbar.setActive(true)
            host.focus()
        }
    }
    private func scheduleRender() {
        guard !pendingRender else { return }
        pendingRender = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pendingRender = false
            if active { refresh() }
        }
    }
    private func refresh() {
        lastDataCount = file.hexData.count
        let settings = AppSettings.shared
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = EditorPalette.theme(themeName: dark ? settings.editorThemeDark : settings.editorThemeLight, dark: dark)
        layer?.backgroundColor = palette.background.cgColor
        var editorActions = actions
        editorActions.onFocused = { [weak self] in self?.claimFocus() }
        host.configure(palette: palette, actions: editorActions)
        toolbar.refresh()
        status.refresh()
        status.isHidden = !settings.showEditorStatusBar
        conflict.isHidden = !file.hasExternalConflict
        error.isHidden = file.saveError == nil
        conflict.configure(conflict: true)
        error.configure(conflict: false, error: file.saveError)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        var top: CGFloat = 0
        for notice in [conflict, error] where !notice.isHidden {
            notice.frame = NSRect(x: 0, y: top, width: bounds.width, height: 32)
            top += 32
        }
        toolbar.frame = NSRect(x: 0, y: top, width: bounds.width, height: toolbar.preferredHeight)
        top = toolbar.frame.maxY
        let footer: CGFloat = status.isHidden ? 0 : 24
        host.frame = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top - footer))
        status.frame = NSRect(x: 0, y: max(top, bounds.height - footer), width: bounds.width, height: footer)
    }
}
