import AppKit
import Combine

/// 原生 Markdown 窗格负责两种编辑模式、预览分栏和控件布局。
final class MarkdownFilePaneView: NSView, PaneContentSurface {
    var surfaceView: NSView { self }
    override var isFlipped: Bool { true }

    private let file: FileTab
    private let preferences: UserDefaults
    private let status: NativeTextStatusBar
    private let conflict: NativeFileNoticeView
    private let error: NativeFileNoticeView
    private let splitter = FilePreviewSplitHandle()
    private let floatingControls = NSGlassEffectView()
    private let floatingContent = NSView()
    let modeButton = HexToolbarActionButton()
    let previewButton = HexToolbarActionButton()
    private(set) var source: SourceEditorHostView?
    private(set) var wysiwyg: NativeMarkdownWysiwygView?
    private(set) var preview: NativeMarkdownPreviewView?
    private(set) var mode: MarkdownEditorMode = .wysiwyg
    private var previewEnabled = false
    private var splitFraction: CGFloat = 0.5
    private var subscriptions = Set<AnyCancellable>()
    private var configurationPending = false
    private var statusPending = false
    private var visible = true
    private var active = false
    private var focused = false
    private var actions = PaneContentActions()

    init(file: FileTab, preferences: UserDefaults = .standard) {
        self.file = file
        self.preferences = preferences
        status = NativeTextStatusBar(file: file)
        conflict = NativeFileNoticeView(file: file)
        error = NativeFileNoticeView(file: file)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        splitter.isSideBySide = true
        floatingControls.contentView = floatingContent
        floatingControls.cornerRadius = 7
        if #available(macOS 27, *) { floatingControls.effectIsInteractive = true }
        for view in [conflict, error, splitter, status, floatingControls] { addSubview(view) }

        splitter.onFocused = { [weak self] in self?.claimFocus() }
        splitter.onChange = { [weak self] fraction, commit in
            guard let self, active else { return }
            splitFraction = fraction
            splitter.fraction = fraction
            needsLayout = true
            layoutSubtreeIfNeeded()
            if commit { preferences.set(Double(fraction), forKey: "markdownPreviewSplitFraction") }
        }
        modeButton.onInvoke = { [weak self] in
            guard let self, active else { return }
            claimFocus()
            preferences.set(mode.other.rawValue, forKey: "markdownEditorMode")
            configure()
        }
        previewButton.onInvoke = { [weak self] in
            guard let self, active, mode == .source else { return }
            claimFocus()
            preferences.set(!previewEnabled, forKey: "markdownPreviewEnabled")
            configure()
        }
        previewButton.image = NSImage(systemSymbolName: "square.split.2x1", accessibilityDescription: nil)
        status.readWrap = { [weak self] in self?.wrapsLines ?? true }
        status.writeWrap = { [weak self] enabled in self?.preferences.set(enabled, forKey: "markdownWrapLines") }
        status.onWrapChanged = { [weak self] in self?.configure() }
        for notice in [conflict, error] { notice.onFocused = { [weak self] in self?.claimFocus() } }
        status.onFocused = { [weak self] in self?.claimFocus() }

        for publisher in [file.objectWillChange.eraseToAnyPublisher(),
                          ScriptRunner.shared.objectWillChange.eraseToAnyPublisher(),
                          L10n.shared.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in self?.scheduleStatus() }.store(in: &subscriptions)
        }
        for publisher in [Theme.changes.objectWillChange.eraseToAnyPublisher(),
                          AppSettings.shared.objectWillChange.eraseToAnyPublisher(),
                          NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: preferences)
                            .map { _ in () }.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in self?.scheduleConfiguration() }.store(in: &subscriptions)
        }
        refreshStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var wrapsLines: Bool { preferences.object(forKey: "markdownWrapLines") as? Bool ?? true }
    private var showsPreview: Bool { mode == .source && previewEnabled }

    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {
        self.actions = actions
        if focused && !isFocused {
            source?.commitMarkedText()
            if wysiwyg?.textView?.hasMarkedText() == true { wysiwyg?.textView?.unmarkText() }
            file.saveOnEditorFocusLost()
        }
        let focusChanged = focused != isFocused
        focused = isFocused
        if focusChanged { scheduleConfiguration() }
    }
    func setVisible(_ visible: Bool) { self.visible = visible; updateActivity() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateActivity() }
    override func viewDidHide() { super.viewDidHide(); updateActivity() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateActivity() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); scheduleConfiguration() }

    private func claimFocus() {
        guard active else { return }
        focused = true
        actions.onFocused()
    }

    private func updateActivity() {
        let next = visible && window != nil && !isHiddenOrHasHiddenAncestor
        guard active != next else { return }
        active = next
        status.setActive(next)
        if next {
            configure()
        } else {
            source?.setVisible(false)
            wysiwyg?.setVisible(false)
            preview?.setVisible(false)
            file.saveOnEditorFocusLost()
        }
    }

    private func scheduleConfiguration() {
        guard active, !configurationPending else { return }
        configurationPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            configurationPending = false
            if active { configure() }
        }
    }

    private func configure() {
        let next = preferences.string(forKey: "markdownEditorMode").flatMap(MarkdownEditorMode.init(rawValue:)) ?? .wysiwyg
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let settings = AppSettings.shared
        let themeName = dark ? settings.editorThemeDark : settings.editorThemeLight
        let palette = EditorPalette.theme(themeName: themeName, dark: dark)
        let font = TerminalFont.current()
        layer?.backgroundColor = palette.background.cgColor
        mode = next
        previewEnabled = preferences.bool(forKey: "markdownPreviewEnabled")
        if !splitter.isDragging {
            let savedFraction = preferences.object(forKey: "markdownPreviewSplitFraction") as? Double ?? 0.5
            splitFraction = savedFraction.isFinite ? min(0.8, max(0.2, savedFraction)) : 0.5
        }

        if mode == .source {
            wysiwyg?.setVisible(false)
            wysiwyg?.removeFromSuperview()
            wysiwyg = nil
            let syntax = SyntaxHighlighting.theme(themeName: themeName, dark: dark)
            if source == nil {
                let editor = SourceEditorHostView(file: file, font: font, palette: palette, syntaxTheme: syntax, wrapLines: wrapsLines)
                editor.setVisible(false)
                source = editor
                addSubview(editor, positioned: .below, relativeTo: splitter)
            }
            source?.configure(font: font, palette: palette, syntaxTheme: syntax, wrapLines: wrapsLines,
                onFocused: { [weak self] in self?.claimFocus() },
                onSplit: { [weak self] edge in self?.actions.onSplit(edge) },
                onNewBrowserTab: { [weak self] url in self?.actions.onNewBrowserTab(url) },
                onNewBrowserPane: { [weak self] url in self?.actions.onNewBrowserPane(url) })
            source?.setFocused(focused)
            source?.setVisible(active)
        } else {
            source?.commitMarkedText()
            source?.setVisible(false)
            source?.removeFromSuperview()
            source = nil
            if wysiwyg?.palette != palette {
                wysiwyg?.setVisible(false)
                wysiwyg?.removeFromSuperview()
                let editor = NativeMarkdownWysiwygView(file: file, palette: palette, font: font)
                editor.setVisible(false)
                wysiwyg = editor
                addSubview(editor, positioned: .below, relativeTo: splitter)
            }
            wysiwyg?.configure(focused: focused, font: font, onFocused: { [weak self] in self?.claimFocus() })
            wysiwyg?.setVisible(active)
        }

        if showsPreview {
            let colors = MarkdownPreviewPalette.make(themeName: themeName, dark: dark)
            if preview == nil {
                let view = NativeMarkdownPreviewView(file: file, palette: colors, onOpenURL: { _ in })
                view.setVisible(false)
                preview = view
                addSubview(view, positioned: .below, relativeTo: splitter)
            }
            preview?.configure(palette: colors, onOpenURL: { [weak self] url in self?.openPreviewURL(url) })
        }
        preview?.isHidden = !showsPreview
        preview?.setVisible(active && showsPreview)
        splitter.isHidden = !showsPreview
        refreshStatus()
    }

    private func openPreviewURL(_ url: URL) {
        if url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http" {
            actions.onNewBrowserTab(url.absoluteString)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private func scheduleStatus() {
        guard active, !statusPending else { return }
        statusPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            statusPending = false
            if active { refreshStatus() }
        }
    }

    private func refreshStatus() {
        modeButton.image = NSImage(systemSymbolName: mode.other.systemImage, accessibilityDescription: nil)
        modeButton.toolTip = mode.other.switchToTooltip
        modeButton.setAccessibilityLabel(modeButton.toolTip)
        previewButton.toolTip = L10n.t(showsPreview ? "Hide Markdown Preview" : "Show Markdown Preview")
        previewButton.setAccessibilityLabel(previewButton.toolTip)
        previewButton.contentTintColor = showsPreview ? Theme.accent : .secondaryLabelColor
        previewButton.isHidden = mode != .source
        let controls = mode == .source ? [modeButton, previewButton] : [modeButton]
        status.showsWrap = mode == .source
        status.isHidden = !AppSettings.shared.showEditorStatusBar
        if status.isHidden {
            if !status.accessoryControls.isEmpty { status.accessoryControls = [] }
            for control in controls where control.superview !== floatingContent { floatingContent.addSubview(control) }
        } else if status.accessoryControls != controls {
            status.accessoryControls = controls
        }
        floatingControls.isHidden = !status.isHidden
        status.refresh()
        conflict.isHidden = !file.hasExternalConflict
        error.isHidden = file.saveError == nil
        conflict.configure(conflict: true)
        error.configure(conflict: false, error: file.saveError)
        splitter.setAccessibilityLabel(L10n.t("Resize Markdown Preview"))
        needsLayout = true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if active, focused, !status.isHidden, !status.formatters.isEmpty, flags == [.command, .option],
           event.charactersIgnoringModifiers?.lowercased() == "p",
           let responder = window?.firstResponder as? NSView, responder.isDescendant(of: self) {
            status.formatFirst()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func layout() {
        super.layout()
        var top: CGFloat = 0
        for notice in [conflict, error] where !notice.isHidden {
            notice.frame = NSRect(x: 0, y: top, width: bounds.width, height: 32)
            top += 32
        }
        let footer = status.isHidden ? 0.0 : 24.0
        let height = max(0, bounds.height - top - footer)
        let divider = showsPreview ? min(7, bounds.width) : 0
        let available = max(0, bounds.width - divider)
        let minimum = min(160, available / 2)
        let left = showsPreview ? min(max(available * splitFraction, minimum), available - minimum) : available
        let editorFrame = NSRect(x: 0, y: top, width: left, height: height)
        source?.frame = editorFrame
        wysiwyg?.frame = editorFrame
        if showsPreview {
            splitter.availableLength = available
            splitter.fraction = splitFraction
            splitter.frame = NSRect(x: left, y: top, width: divider, height: height)
            preview?.frame = NSRect(x: left + divider, y: top, width: available - left, height: height)
        }
        status.frame = NSRect(x: 0, y: max(top, bounds.height - footer), width: bounds.width, height: footer)
        let floatingWidth: CGFloat = mode == .source ? 62 : 32
        floatingControls.frame = NSRect(x: max(0, bounds.width - floatingWidth - 8), y: top + 8,
                                       width: floatingWidth, height: 26)
        floatingContent.frame = floatingControls.bounds
        if status.isHidden {
            modeButton.frame = NSRect(x: 3, y: 2, width: 26, height: 22)
            previewButton.frame = NSRect(x: 33, y: 2, width: 26, height: 22)
        }
    }
}
