import AppKit

/// 查找与替换只更新原生控件；查询和字节版本变化才启动后台搜索。
final class HexEditorToolbar: NSView {
    let findInput = HexSingleLineInput()
    let replaceInput = HexSingleLineInput()
    private let findMode = NSSegmentedControl(labels: ["TEXT", "HEX"], trackingMode: .selectOne, target: nil, action: nil)
    private let replaceMode = NSSegmentedControl(labels: ["TEXT", "HEX"], trackingMode: .selectOne, target: nil, action: nil)
    private let matchCase = HexToolbarActionButton()
    private let previous = HexToolbarActionButton()
    private let next = HexToolbarActionButton()
    private let expand = HexToolbarActionButton()
    private let overflow = HexToolbarActionButton()
    private let replace = HexToolbarActionButton()
    private let replaceAll = HexToolbarActionButton()
    private let replaceOverflow = HexToolbarActionButton()
    private let count = NSTextField(labelWithString: "")
    private let error = NSImageView()
    private let file: FileTab
    private var searchTask: Task<Void, Never>?
    private var lastSearchRequest: HexSearchRequest?
    private var lastLanguage: AppLanguage?
    private var active = false
    private var canAct: Bool { active && file.hexFindOwner === self }
    private(set) var isReplaceExpanded = false
    var onHeightChanged: () -> Void = {}
    var onFocused: () -> Void = {}
    var onFocusEditor: () -> Void = {}
    var preferredHeight: CGFloat { isReplaceExpanded ? 64 : 32 }
    override var isFlipped: Bool { true }
    var ownsFocus: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: self)
    }
    init(file: FileTab) {
        self.file = file
        super.init(frame: .zero)
        wantsLayer = true
        for control in [findMode, replaceMode] {
            control.controlSize = .mini
            control.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            control.target = self
        }
        findMode.action = #selector(changeFindMode)
        replaceMode.action = #selector(changeReplaceMode)
        matchCase.title = "Aa"
        previous.image = NSImage(systemSymbolName: "chevron.up", accessibilityDescription: nil)
        next.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        overflow.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        replaceOverflow.image = overflow.image
        error.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        error.contentTintColor = .systemOrange
        count.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        count.usesSingleLineMode = true
        for child in [findInput, findMode, matchCase, previous, next, count, error, expand, overflow, replaceInput, replaceMode, replace, replaceAll, replaceOverflow] { addSubview(child) }
        findInput.onChange = { [weak self] text in
            guard let self, canAct else { return }
            if file.hexFindQuery != text { file.hexFindQuery = text }
        }
        replaceInput.onChange = { [weak self] text in
            guard let self, canAct else { return }
            if file.hexReplaceQuery != text { file.hexReplaceQuery = text }
        }
        findInput.onSubmit = { [weak self] reverse in guard let self else { return }; act { file.hexShowNextMatch(delta: reverse ? -1 : 1) } }
        replaceInput.onSubmit = { [weak self] _ in guard let self else { return }; act { file.hexReplaceCurrentMatch() } }
        for field in [findInput, replaceInput] {
            field.onFocus = { [weak self] in guard let self, active else { return }; onFocused() }
            field.onEscape = { [weak self] in self?.onFocusEditor() }
            field.editor.onFindAction = { [weak self] action in guard let self else { return }; act { self.handle(action) } }
        }
        matchCase.onInvoke = { [weak self] in guard let self else { return }; act { file.hexFindIgnoreCase.toggle() } }
        previous.onInvoke = { [weak self] in guard let self else { return }; act { file.hexShowNextMatch(delta: -1) } }
        next.onInvoke = { [weak self] in guard let self else { return }; act { file.hexShowNextMatch(delta: 1) } }
        expand.onInvoke = { [weak self] in guard let self else { return }; act { self.setReplaceExpanded(!self.isReplaceExpanded) } }
        replace.onInvoke = { [weak self] in guard let self else { return }; act { file.hexReplaceCurrentMatch() } }
        replaceAll.onInvoke = { [weak self] in guard let self else { return }; act { file.hexReplaceAllMatches() } }
        overflow.onInvoke = { [weak self] in guard let self else { return }; act { self.showOverflow(replacement: false) } }
        replaceOverflow.onInvoke = { [weak self] in guard let self else { return }; act { self.showOverflow(replacement: true) } }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func refresh() {
        if lastLanguage != L10n.shared.language { lastLanguage = L10n.shared.language; lastSearchRequest = nil }
        layer?.backgroundColor = Theme.background.withAlphaComponent(AppSettings.shared.terminalBackgroundOpacity).cgColor
        findInput.configure(text: file.hexFindQuery, placeholder: L10n.t("Search"), symbol: "magnifyingglass")
        replaceInput.configure(text: file.hexReplaceQuery, placeholder: L10n.t("Replace with…"), symbol: "arrow.2.squarepath")
        findMode.selectedSegment = file.hexFindMode == .text ? 0 : 1
        replaceMode.selectedSegment = file.hexReplaceMode == .text ? 0 : 1
        for control in [findMode, replaceMode] {
            control.setLabel(L10n.t("TEXT"), forSegment: 0)
            control.setLabel(L10n.t("HEX"), forSegment: 1)
            control.setAccessibilityLabel(L10n.t(control === findMode ? "Search mode" : "Replacement mode"))
        }
        findMode.toolTip = L10n.t(file.hexFindMode == .hex ? "Hex Search" : "Text Search")
        replaceMode.toolTip = L10n.t(file.hexReplaceMode == .hex ? "Hex Search" : "Text Search")
        matchCase.isEnabled = file.hexFindMode == .text
        matchCase.contentTintColor = file.hexFindIgnoreCase ? Theme.cursor : .secondaryLabelColor
        previous.isEnabled = !file.hexMatches.isEmpty
        next.isEnabled = previous.isEnabled
        replace.isEnabled = previous.isEnabled
        replaceAll.isEnabled = previous.isEnabled
        for (button, title) in [(matchCase, "Match Case"), (previous, "Find Previous"), (next, "Find Next"), (replace, "Replace Current Match"), (replaceAll, "Replace All Matches"), (overflow, "More"), (replaceOverflow, "More")] {
            button.toolTip = L10n.t(title)
            button.setAccessibilityLabel(button.toolTip)
        }
        expand.image = NSImage(systemSymbolName: isReplaceExpanded ? "chevron.up" : "chevron.down", accessibilityDescription: nil)
        expand.toolTip = L10n.t(isReplaceExpanded ? "Hide Replace" : "Show Replace")
        expand.setAccessibilityLabel(expand.toolTip)
        replace.title = L10n.t("Replace")
        replaceAll.title = L10n.t("Replace All")
        error.isHidden = file.hexSearchError == nil
        error.toolTip = file.hexSearchError
        error.setAccessibilityLabel(file.hexSearchError)
        count.isHidden = file.hexSearchError != nil || file.hexFindQuery.isEmpty
        count.stringValue = file.hexMatches.isEmpty ? "0/0" : "\(file.hexCurrentMatchIndex + 1)/\(file.hexMatches.count)"
        count.textColor = file.hexMatches.isEmpty ? .systemRed : .secondaryLabelColor
        count.toolTip = file.hexMatches.isEmpty ? L10n.t("No matches") : count.stringValue
        count.setAccessibilityLabel(L10n.format("%d of %d matches", file.hexMatches.isEmpty ? 0 : file.hexCurrentMatchIndex + 1, file.hexMatches.count))
        if canAct, lastSearchRequest != file.hexSearchRequest {
            lastSearchRequest = file.hexSearchRequest
            searchTask?.cancel()
            if !file.hexFindQuery.isEmpty || !file.hexMatches.isEmpty || file.hexSearchError != nil || file.hexCurrentMatchIndex != 0 {
                searchTask = Task { [weak file] in await file?.performHexSearchAsync() }
            } else { searchTask = nil }
        }
        needsLayout = true
    }
    func setActive(_ active: Bool, claimOwnership: Bool = true) {
        guard self.active != active || (active && claimOwnership && file.hexFindOwner !== self) else { return }
        self.active = active
        if active {
            if claimOwnership {
                file.hexFindOwner = self
                file.onHexFindAction = { [weak self] action in self?.handle(action) }
            }
            refresh()
        } else {
            searchTask?.cancel()
            searchTask = nil
            lastSearchRequest = nil
            if file.hexFindOwner === self { file.cancelHexSearch(); file.hexFindOwner = nil; file.onHexFindAction = nil }
        }
    }
    func handle(_ action: FindAction) {
        guard canAct else { return }
        switch action {
        case .show: findInput.focus()
        case .replace: setReplaceExpanded(true); replaceInput.focus()
        case .hide: onFocusEditor()
        case .next: file.hexShowNextMatch(delta: 1)
        case .previous: file.hexShowNextMatch(delta: -1)
        case .useSelection:
            if findInput.editor.hasMarkedText() { findInput.editor.unmarkText() }
            file.useHexSelectionForFind()
        }
    }
    func setReplaceExpanded(_ expanded: Bool) {
        guard isReplaceExpanded != expanded else { return }
        if !expanded, let responder = window?.firstResponder as? NSView, responder.isDescendant(of: replaceInput) { findInput.focus(selectAll: false) }
        isReplaceExpanded = expanded
        for view in [replaceInput, replaceMode, replace, replaceAll, replaceOverflow] { view.isHidden = !expanded }
        refresh()
        onHeightChanged()
    }
    override func layout() {
        super.layout()
        let inline = bounds.width >= 480
        let countWidth: CGFloat = count.isHidden ? (error.isHidden ? 0 : 14) : min(80, max(34, count.fittingSize.width + 4))
        let modeFont = findMode.font ?? .systemFont(ofSize: 10)
        let labelWidth = [L10n.t("TEXT"), L10n.t("HEX")].map { ($0 as NSString).size(withAttributes: [.font: modeFont]).width }.max() ?? 0
        let preferredModeWidth = max(78, ceil(labelWidth * 2) + 28)
        let showsMode = bounds.width >= max(260, preferredModeWidth + countWidth + 133)
        let modeWidth: CGFloat = showsMode ? preferredModeWidth : 0
        let actionsWidth: CGFloat = inline ? 22 + 18 + 18 + 18 + 20 : 18
        let gaps: CGFloat = inline ? 35 : (showsMode ? 15 : 10)
        let fieldWidth = min(180, max(30, bounds.width - 20 - modeWidth - countWidth - actionsWidth - gaps))
        findInput.frame = NSRect(x: 10, y: 6, width: fieldWidth, height: 20)
        var x = findInput.frame.maxX + 5
        findMode.isHidden = !showsMode
        if showsMode { findMode.frame = NSRect(x: x, y: 6, width: modeWidth, height: 20); x += modeWidth + 5 }
        for button in [matchCase, previous, next, expand] { button.isHidden = !inline }
        if inline {
            for (button, width) in [(matchCase, CGFloat(22)), (previous, 18), (next, 18)] { button.frame = NSRect(x: x, y: 7, width: width, height: 18); x += width + 5 }
        }
        count.frame = NSRect(x: x, y: 8, width: countWidth, height: 16)
        error.frame = NSRect(x: x, y: 9, width: 12, height: 12)
        x += countWidth + 5
        expand.frame = NSRect(x: x, y: 7, width: 18, height: 18)
        overflow.isHidden = inline
        overflow.frame = NSRect(x: min(x, max(10, bounds.width - 28)), y: 7, width: 18, height: 18)
        for view in [replaceInput, replaceMode, replace, replaceAll, replaceOverflow] { view.isHidden = !isReplaceExpanded }
        guard isReplaceExpanded else { return }
        let inlineReplace = bounds.width >= 430
        let replaceActions: CGFloat = inlineReplace ? replace.fittingSize.width + replaceAll.fittingSize.width + 15 : 23
        let replaceFieldWidth = min(150, max(30, bounds.width - 25 - modeWidth - replaceActions - (showsMode ? 5 : 0)))
        replaceInput.frame = NSRect(x: 10, y: 38, width: replaceFieldWidth, height: 20)
        x = replaceInput.frame.maxX + 5
        replaceMode.isHidden = !showsMode
        if showsMode { replaceMode.frame = NSRect(x: x, y: 38, width: modeWidth, height: 20); x += modeWidth + 5 }
        replace.isHidden = !inlineReplace
        replaceAll.isHidden = !inlineReplace
        replaceOverflow.isHidden = inlineReplace
        if inlineReplace {
            for button in [replace, replaceAll] { let width = button.fittingSize.width + 6; button.frame = NSRect(x: x, y: 39, width: width, height: 18); x += width + 5 }
        } else { replaceOverflow.frame = NSRect(x: min(x, max(10, bounds.width - 28)), y: 39, width: 18, height: 18) }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
    func makeOverflowMenu(replacement: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, enabled: Bool = true, checked: Bool = false, action: @escaping () -> Void) {
            let item = NativeMenuAction.item(title: L10n.t(title), checked: checked) { [weak self] in
                guard let self else { return }
                act(action)
            }
            item.isEnabled = enabled
            menu.addItem(item)
        }
        for mode in HexSearchMode.allCases {
            let selected = replacement ? file.hexReplaceMode : file.hexFindMode
            add(mode == .text ? "Text Search" : "Hex Search", checked: selected == mode) { [weak file] in
                if replacement { file?.hexReplaceMode = mode } else { file?.hexFindMode = mode }
            }
        }
        menu.addItem(.separator())
        if replacement {
            add("Replace", enabled: !file.hexMatches.isEmpty) { [weak file] in file?.hexReplaceCurrentMatch() }
            add("Replace All", enabled: !file.hexMatches.isEmpty) { [weak file] in file?.hexReplaceAllMatches() }
        } else {
            add("Match Case", enabled: file.hexFindMode == .text, checked: !file.hexFindIgnoreCase) { [weak file] in file?.hexFindIgnoreCase.toggle() }
            add("Find Previous", enabled: !file.hexMatches.isEmpty) { [weak file] in file?.hexShowNextMatch(delta: -1) }
            add("Find Next", enabled: !file.hexMatches.isEmpty) { [weak file] in file?.hexShowNextMatch(delta: 1) }
            add(isReplaceExpanded ? "Hide Replace" : "Show Replace") { [weak self] in guard let self, canAct else { return }; setReplaceExpanded(!isReplaceExpanded) }
        }
        return menu
    }
    private func showOverflow(replacement: Bool) {
        let button = replacement ? replaceOverflow : overflow
        makeOverflowMenu(replacement: replacement).popUp(positioning: nil, at: NSPoint(x: button.frame.minX, y: button.frame.maxY + 2), in: self)
    }
    private func act(_ action: () -> Void) {
        guard active else { return }
        onFocused()
        guard canAct else { return }
        action()
    }
    @objc private func changeFindMode() {
        let mode: HexSearchMode = findMode.selectedSegment == 0 ? .text : .hex
        act { file.hexFindMode = mode }
    }
    @objc private func changeReplaceMode() {
        let mode: HexSearchMode = replaceMode.selectedSegment == 0 ? .text : .hex
        act { file.hexReplaceMode = mode }
    }
}

final class HexToolbarActionButton: NSButton {
    var onInvoke: () -> Void = {}
    private var pressedAction: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        wantsLayer = true
        font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        contentTintColor = .secondaryLabelColor
        target = self
        action = #selector(invoke)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseDown(with event: NSEvent) { pressedAction = onInvoke; defer { pressedAction = nil }; super.mouseDown(with: event) }
    private var hovered = false
    override var isEnabled: Bool { didSet { updateHover() } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateHover() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateHover() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateHover() }
    override func layout() {
        super.layout()
        layer?.cornerRadius = title.isEmpty ? min(bounds.width, bounds.height) / 2 : 4
    }
    private func updateHover() { layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(hovered && isEnabled ? 0.08 : 0).cgColor }
    @objc private func invoke() { (pressedAction ?? onInvoke)() }
}
