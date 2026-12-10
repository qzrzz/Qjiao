import AppKit
import Combine

/// 原生查找栏只观察搜索状态；输入与匹配计数不会刷新整个终端 pane。
final class TerminalFindBar: NSView, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    private let find: TerminalFind
    private let field = NSTextField()
    private let searchIcon = NSImageView()
    private let counter = NSTextField(labelWithString: "")
    private let previous = NSButton()
    private let next = NSButton()
    private let close = NSButton()
    private var subscriptions = Set<AnyCancellable>()
    private var pendingUpdate = false
    private var lastFocusRequest = -1
    private var wasPresented = false
    var isPaneVisible = true {
        didSet { if isPaneVisible && !oldValue && find.isPresented { focusField() } }
    }

    init(find: TerminalFind) {
        self.find = find
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        field.delegate = self
        field.font = .systemFont(ofSize: 12)
        field.focusRingType = .none
        field.isBordered = false
        field.drawsBackground = false
        field.maximumNumberOfLines = 1
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        field.target = self
        field.action = #selector(searchChanged)
        counter.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        counter.alignment = .right
        for (button, symbol, action) in [
            (previous, "chevron.up", #selector(previousMatch)),
            (next, "chevron.down", #selector(nextMatch)),
            (close, "xmark", #selector(dismiss)),
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.isBordered = false
            button.target = self
            button.action = action
            addSubview(button)
        }
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.contentTintColor = .secondaryLabelColor
        searchIcon.setAccessibilityElement(false)
        addSubview(searchIcon)
        addSubview(field)
        addSubview(counter)
        find.objectWillChange.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        L10n.shared.objectWillChange.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        Theme.changes.objectWillChange.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        render()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func scheduleUpdate() {
        guard !pendingUpdate else { return }
        pendingUpdate = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingUpdate = false
            self.render()
        }
    }

    private func render() {
        let presented = find.isPresented
        isHidden = !presented
        if field.stringValue != find.query { field.stringValue = find.query }
        field.placeholderString = L10n.t("Find")
        previous.toolTip = L10n.t("Previous match")
        previous.setAccessibilityLabel(L10n.t("Previous match"))
        next.toolTip = L10n.t("Next match")
        next.setAccessibilityLabel(L10n.t("Next match"))
        close.toolTip = L10n.t("Close find bar")
        close.setAccessibilityLabel(L10n.t("Close find bar"))
        if !find.query.isEmpty, let total = find.total {
            if total == 0 { counter.stringValue = "0/0" }
            else if let selected = find.selected { counter.stringValue = "\(min(selected + 1, total))/\(total)" }
            else { counter.stringValue = String(total) }
        } else { counter.stringValue = "" }
        counter.textColor = find.total == 0 ? .systemRed : .secondaryLabelColor
        previous.isEnabled = (find.total ?? 0) > 0
        next.isEnabled = previous.isEnabled
        layer?.backgroundColor = Theme.background.cgColor
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        if presented, lastFocusRequest != find.focusRequest {
            lastFocusRequest = find.focusRequest
            focusField()
        }
        if !presented && wasPresented && isPaneVisible { find.restoreTerminalFocus() }
        wasPresented = presented
    }

    override func layout() {
        super.layout()
        let x = bounds.width - 8
        close.frame = NSRect(x: x - 18, y: 6, width: 18, height: 18)
        next.frame = NSRect(x: x - 42, y: 6, width: 18, height: 18)
        previous.frame = NSRect(x: x - 66, y: 6, width: 18, height: 18)
        counter.frame = NSRect(x: x - 124, y: 7, width: 52, height: 16)
        searchIcon.frame = NSRect(x: 8, y: 9, width: 12, height: 12)
        field.frame = NSRect(x: 26, y: 6, width: max(20, x - 156), height: 18)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, find.isPresented { focusField() }
    }

    private func focusField() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isPaneVisible, self.find.isPresented,
                  let window = self.window, window.isKeyWindow, NSApp.isActive else { return }
            if window.makeFirstResponder(self.field) { self.field.currentEditor()?.selectAll(nil) }
        }
    }

    func controlTextDidChange(_ notification: Notification) { searchChanged() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { find.dismiss(); return true }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            find.navigate(forward: !(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false))
            return true
        }
        return false
    }
    @objc private func searchChanged() { if find.query != field.stringValue { find.query = field.stringValue } }
    @objc private func previousMatch() { find.navigate(forward: false) }
    @objc private func nextMatch() { find.navigate(forward: true) }
    @objc private func dismiss() { find.dismiss() }
}
