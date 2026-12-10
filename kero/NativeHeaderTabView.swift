import AppKit
import Combine

final class NativeHeaderTabView: NSView, NSTextFieldDelegate {
    private let icon = NSImageView()
    private let fileIcon = NativeMaterialFileIconView()
    private let terminalIcon = NativeTerminalAppIconView()
    private let label = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let mark = NSImageView()
    private let trailingDot = NSView()
    private let spinner = NSProgressIndicator()
    private let close = NSButton()
    private var rename: NSTextField?
    private var hover = false
    private var selected = false
    private var iconOnly = false
    private var dragging = false
    private var running = false
    private var isDirty = false
    private var unread = false
    private var start: NSPoint?
    private var pressedDrag = false
    private var area: NSTrackingArea?
    private weak var tab: PaneTab?
    private weak var observedBrowser: BrowserTab?
    private var browserObservation: AnyCancellable?
    private var statusSnapshot: Status?
    var onSelect: () -> Void = {}
    var onClose: () -> Void = {}
    var onDrag: (NSPoint, NSEvent) -> Void = { _, _ in }
    var onRelease: () -> Void = {}
    var onRename: (String?) -> Void = { _ in }
    var onMenu: () -> NSMenu? = { nil }
    var isRenaming: Bool { rename != nil }
    var isTerminal: Bool { if case .session? = tab?.focusedContent { true } else { false } }
    override var isFlipped: Bool { true }

    private struct Status: Equatable {
        let symbol: String?
        let color: NSColor?
        let running: Bool
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        clipsToBounds = true
        label.font = SidebarTypography.bodyNSFont
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        badge.font = .monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        badge.alignment = .center
        badge.textColor = .tertiaryLabelColor
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 3
        icon.imageScaling = .scaleProportionallyDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 3
        icon.layer?.masksToBounds = true
        trailingDot.wantsLayer = true
        trailingDot.layer?.cornerRadius = 2.5
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        close.isBordered = false
        close.imagePosition = .imageOnly
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
        close.target = self
        close.action = #selector(closeTab)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        [icon, fileIcon, terminalIcon, label, badge, mark, trailingDot, spinner, close].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(tab: PaneTab, selected: Bool, iconOnly: Bool, dragging: Bool, running: Bool) {
        self.tab = tab
        self.selected = selected
        self.iconOnly = iconOnly
        self.dragging = dragging
        self.running = running
        label.stringValue = tab.displayTitle ?? L10n.t("Untitled Tab")
        setAccessibilityLabel(label.stringValue)
        setAccessibilitySelected(selected)
        close.setAccessibilityLabel(L10n.t("Close"))
        if tab.allPanes.count > 1 {
            badge.stringValue = String(tab.allPanes.count)
            badge.setAccessibilityLabel(L10n.format("%d panes", tab.allPanes.count))
        } else { badge.stringValue = "" }
        updateIcon()
        updateChrome()
    }

    func reset() {
        if let rename {
            self.rename = nil
            rename.removeFromSuperview()
        }
        tab = nil
        observedBrowser = nil
        browserObservation = nil
        hover = false
        pressedDrag = false
        start = nil
        statusSnapshot = nil
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        MacTooltipPresenter.hide(for: self)
    }

    private func updateIcon() {
        let content = tab?.focusedContent
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let tint = selected ? Theme.cursor : Theme.secondaryForeground
        var status = Status(symbol: nil, color: nil, running: false)
        var browser: BrowserTab?
        unread = false
        isDirty = content?.isDirty == true
        icon.isHidden = true
        terminalIcon.isHidden = true
        fileIcon.isHidden = true

        switch content {
        case .browser(let tab):
            browser = tab
            icon.image = tab.favicon ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
            icon.contentTintColor = tint
            icon.alphaValue = selected ? 1 : 0.78
            icon.isHidden = false
        case .session(let session):
            if let source = session.foregroundAppIcon {
                terminalIcon.configure(source: source, size: 16, isSelected: selected, isDark: dark)
                terminalIcon.isHidden = false
            } else { showSymbol("terminal", tint: tint) }
            let watcher = AgentWatcher.shared
            unread = watcher.isUnread(sessionID: session.id)
            let agent = watcher.snapshot(for: session.id)?.status
            if agent == .working {
                status = Status(symbol: "circle.fill", color: .systemGreen, running: false)
            } else if agent == .blocked {
                status = Status(symbol: "circle.fill", color: .systemOrange, running: false)
            } else if unread, iconOnly {
                status = Status(symbol: "circle.fill", color: .systemBlue, running: false)
            } else if !unread, tab?.isTaskRunning == true || session.isTaskRunning {
                let failed = tab?.taskHasError == true || session.taskHasError
                status = Status(symbol: failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                                color: failed ? .systemRed : .systemBlue, running: running)
            }
        default:
            if let name = content?.materialFileName {
                fileIcon.configure(fileName: name, isDirectory: false, isExpanded: false, isRoot: false, size: 16, isDark: dark)
                fileIcon.isHidden = false
            } else { showSymbol(content?.systemImage ?? "terminal", tint: tint) }
            if iconOnly, isDirty { status = Status(symbol: "circle.fill", color: Theme.secondaryForeground, running: false) }
        }

        if status != statusSnapshot {
            statusSnapshot = status
            mark.image = status.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            mark.contentTintColor = status.color
            mark.isHidden = status.symbol == nil || status.running
            if status.running {
                spinner.isHidden = false
                spinner.startAnimation(nil)
            } else {
                spinner.stopAnimation(nil)
                spinner.isHidden = true
            }
        }
        if observedBrowser !== browser {
            browserObservation = browser?.objectWillChange.sink { [weak self, weak browser] _ in
                Task { @MainActor [weak self, weak browser] in
                    guard let self, observedBrowser === browser else { return }
                    if let tab { configure(tab: tab, selected: selected, iconOnly: iconOnly, dragging: dragging, running: running) }
                }
            }
            observedBrowser = browser
        }
    }

    private func showSymbol(_ name: String, tint: NSColor) {
        icon.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        icon.contentTintColor = tint
        icon.alphaValue = 1
        icon.isHidden = false
    }

    private func updateChrome() {
        close.isHidden = !selected || !hover || dragging || iconOnly || isRenaming
        badge.isHidden = badge.stringValue.isEmpty || iconOnly || isRenaming
        label.isHidden = iconOnly || isRenaming
        trailingDot.isHidden = iconOnly || !close.isHidden || !(unread || isDirty) || isRenaming
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = !selected && hover && !dragging ? NSColor.labelColor.withAlphaComponent(0.05).cgColor : nil
            badge.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            trailingDot.layer?.backgroundColor = (unread ? NSColor.systemBlue : Theme.secondaryForeground).cgColor
            label.textColor = selected ? Theme.foreground : Theme.secondaryForeground
            close.contentTintColor = Theme.secondaryForeground
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let ix = iconOnly ? (bounds.width - 16) / 2 : 9
        let iy = (bounds.height - 16) / 2
        for item in [icon, fileIcon, terminalIcon] { item.frame = NSRect(x: ix, y: iy, width: 16, height: 16) }
        mark.frame = NSRect(x: ix + 11, y: iy + 10, width: 8, height: 8)
        spinner.frame = NSRect(x: ix + 9, y: iy + 8, width: 12, height: 12)
        let right = max(0, bounds.width - 5)
        close.frame = NSRect(x: right - 14, y: (bounds.height - 14) / 2, width: 14, height: 14)
        trailingDot.frame = NSRect(x: right - 9.5, y: (bounds.height - 5) / 2, width: 5, height: 5)
        let statusSpace: CGFloat = close.isHidden && trailingDot.isHidden ? 0 : 19
        let badgeWidth: CGFloat = badge.isHidden ? 0 : 18
        badge.frame = NSRect(x: right - statusSpace - badgeWidth, y: iy + 1, width: badgeWidth, height: 14)
        let titleEnd = right - statusSpace - (badgeWidth > 0 ? badgeWidth + 5 : 0)
        label.frame = NSRect(x: 30, y: max(0, (bounds.height - 18) / 2), width: max(0, titleEnd - 30), height: 18)
        rename?.frame = NSRect(x: 28, y: max(0, (bounds.height - 22) / 2), width: max(0, bounds.width - 34), height: 22)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(next)
        area = next
    }

    override func mouseEntered(with event: NSEvent) {
        hover = true
        updateChrome()
        guard !dragging, !isRenaming, iconOnly || TabStripMetrics.idealTitleWidth(label.stringValue) > label.frame.width + 1 else { return }
        MacTooltipPresenter.scheduleShow(text: label.stringValue, shortcut: nil, anchor: self, position: .top, delay: 0.1)
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        updateChrome()
        MacTooltipPresenter.hide(for: self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === rename || hit === close { return hit }
        return hit == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        MacTooltipPresenter.hide(for: self)
        start = event.locationInWindow
        pressedDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let at = event.locationInWindow
        guard pressedDrag || hypot(start.x - at.x, start.y - at.y) >= 4 else { return }
        pressedDrag = true
        onDrag(start, event)
    }

    func cancelPointerDrag() {
        start = nil
        pressedDrag = false
    }

    override func mouseUp(with event: NSEvent) {
        if pressedDrag { onRelease() }
        else if start != nil, bounds.contains(convert(event.locationInWindow, from: nil)) { onSelect() }
        pressedDrag = false
        start = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? { onMenu() }
    override func accessibilityPerformPress() -> Bool { onSelect(); return true }
    @objc private func closeTab() { onClose() }

    func beginRename() {
        guard rename == nil, window != nil, let tab else { return }
        let editor = NSTextField(string: tab.customName ?? tab.displayTitle ?? "")
        editor.isEditable = true
        editor.isSelectable = true
        editor.font = SidebarTypography.bodyNSFont
        editor.delegate = self
        editor.setAccessibilityLabel(L10n.t("Rename…"))
        rename = editor
        addSubview(editor)
        updateChrome()
        layoutSubtreeIfNeeded()
        editor.selectText(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { finishRename(apply: false); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) { finishRename(apply: true); return true }
        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) { finishRename(apply: true) }

    private func finishRename(apply: Bool) {
        guard let editor = rename else { return }
        let value = (editor.currentEditor()?.string ?? editor.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        rename = nil
        editor.removeFromSuperview()
        if apply { onRename(value.isEmpty ? nil : value) }
        updateChrome()
    }
}
