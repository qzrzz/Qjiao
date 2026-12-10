import AppKit

/// 卡片只保存当前快照；菜单独立捕获动作，避免集合复用时对错误的任务执行操作。
final class NativeTaskCardView: NSView {
    enum Style {
        /// Tasks / Info 面板使用的双栏卡片样式。
        case card
        /// Project 面板使用的单栏透明列表行样式（对齐原 PackageScriptRow）。
        case row
    }

    private let style: Style
    private let label = NSTextField(labelWithString: "")
    private let primary = TaskHoverButton()
    private let restart = TaskHoverButton()
    private let browser = TaskHoverButton()
    private let spinner = NSProgressIndicator()
    private var item: NativeTaskItem?
    private var hovered = false
    private var spinnerRunning = false
    private var tracking: NSTrackingArea?

    init(style: Style = .card) {
        self.style = style
        super.init(frame: .zero)
        setup()
    }

    override init(frame frameRect: NSRect) {
        self.style = .card
        super.init(frame: frameRect)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = style == .row ? 5 : 6
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingTail
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for child in [label, primary, restart, browser, spinner] { addSubview(child) }
        for button in [primary, restart, browser] {
            button.onHoverChanged = { [weak self] in self?.updateStyle() }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ item: NativeTaskItem) {
        self.item = item
        label.stringValue = item.data.name
        toolTip = item.data.tooltip
        primary.isHidden = item.data.status == .stopping
        restart.isHidden = item.data.status != .running
        browser.isHidden = item.data.port == nil
        primary.image = NSImage(systemSymbolName: item.data.status == .running ? "stop.fill" : "play.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10.5, weight: .semibold))
        restart.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        browser.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        primary.onInvoke = { if item.data.status == .running { item.stop() } else { item.run(.normal) } }
        restart.onInvoke = { item.restart(.normal) }
        browser.onInvoke = { item.openPort?() }
        primary.toolTip = L10n.t(item.data.status == .running ? "Stop" : "Run")
        primary.setAccessibilityLabel(primary.toolTip)
        restart.toolTip = L10n.t("Restart")
        restart.setAccessibilityLabel(restart.toolTip)
        if let port = item.data.port {
            browser.toolTip = L10n.format("Open http://localhost:%d in browser", port)
            browser.setAccessibilityLabel(browser.toolTip)
        }
        let stopping = item.data.status == .stopping
        spinner.isHidden = !stopping
        if stopping != spinnerRunning {
            spinnerRunning = stopping
            if stopping { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        }
        updateStyle()
        needsLayout = true
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStyle()
    }

    private func updateStyle() {
        guard let item else { return }
        label.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.secondarySize, weight: .medium)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            label.textColor = hovered || item.data.status == .running ? NSColor.labelColor : NSColor.secondaryLabelColor
            let fill: NSColor
            if style == .row {
                switch item.data.status {
                case .running: fill = NSColor.labelColor.withAlphaComponent(hovered ? 0.11 : 0.07)
                case .stopping: fill = NSColor.systemRed.withAlphaComponent(0.08)
                case .idle: fill = hovered ? NSColor.labelColor.withAlphaComponent(0.05) : .clear
                }
            } else {
                switch item.data.status {
                case .running: fill = Theme.cursor.withAlphaComponent(hovered ? 0.16 : 0.1)
                case .stopping: fill = NSColor.systemRed.withAlphaComponent(0.08)
                case .idle: fill = NSColor.labelColor.withAlphaComponent(hovered ? 0.08 : 0.045)
                }
            }
            layer?.backgroundColor = fill.cgColor
            for button in [primary, restart, browser] {
                let color = button === primary && item.data.status == .running ? NSColor.systemRed : Theme.cursor
                button.contentTintColor = button.hovered ? .white : color
                let showIdleTint = style == .row
                    ? (hovered && button === primary)
                    : hovered
                let alpha: CGFloat = button === browser || (item.data.status == .running && button === primary) ? 0.12 : (showIdleTint ? 0.08 : 0)
                button.layer?.backgroundColor = (button.hovered ? color : color.withAlphaComponent(alpha)).cgColor
            }
        }
    }
    override func layout() {
        super.layout()
        let y = floor((bounds.height - 18) / 2)
        let leftPad: CGFloat = style == .row ? 6 : 4
        primary.frame = NSRect(x: leftPad, y: y, width: 18, height: 18)
        spinner.frame = primary.frame
        var right = bounds.width - leftPad
        for button in [browser, restart] where !button.isHidden {
            right -= 18
            button.frame = NSRect(x: right, y: y, width: 18, height: 18)
            right -= 2
        }
        let font = label.font ?? .systemFont(ofSize: SidebarTypography.secondarySize)
        let textHeight = max(ceil(label.intrinsicContentSize.height), ceil(font.ascender - font.descender + font.leading))
        let textX = primary.frame.maxX + 6
        label.frame = NSRect(x: textX, y: floor((bounds.height - textHeight) / 2), width: max(0, right - textX - 4), height: textHeight)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        tracking = next
        addTrackingArea(next)
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateStyle() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateStyle() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let result = super.hitTest(point)
        if let result, result === label || result.isDescendant(of: label) { return self }
        return result
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let item, item.data.status == .idle { item.run(.normal) }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let item else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) {
            let handler = TaskMenuAction(action)
            let entry = NSMenuItem(title: title, action: #selector(TaskMenuAction.invoke), keyEquivalent: "")
            entry.target = handler
            entry.representedObject = handler
            menu.addItem(entry)
        }
        if let port = item.data.port {
            add(L10n.format("Open http://localhost:%d in browser", port)) { item.openPort?() }
            menu.addItem(.separator())
        }
        if item.data.status == .running {
            add(L10n.t("Stop"), item.stop)
            add(L10n.t("Restart")) { item.restart(.normal) }
        } else { add(L10n.t("Run")) { item.run(.normal) } }
        if let edit = item.editPackage { add(L10n.t("Edit package.json"), edit) }
        menu.addItem(.separator())
        add(L10n.t("Run with time")) { item.run(.withTime) }
        if item.data.isNpm {
            add(L10n.t("Run with --inspect")) { item.run(.withInspect) }
            add(L10n.t("Run with --prof")) { item.run(.withProf) }
        }
        return menu
    }
}
private final class TaskMenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func invoke() { action() }
}
private final class TaskHoverButton: NSButton {
    private(set) var hovered = false
    var onHoverChanged: (() -> Void)?
    var onInvoke: () -> Void = {}
    private var trackingInvocation: (() -> Void)?
    private var tracking: NSTrackingArea?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 4
        target = self
        action = #selector(invoke)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseDown(with event: NSEvent) {
        trackingInvocation = onInvoke
        defer { trackingInvocation = nil }
        super.mouseDown(with: event)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        tracking = next
        addTrackingArea(next)
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; onHoverChanged?() }
    override func mouseExited(with event: NSEvent) { hovered = false; onHoverChanged?() }
    @objc private func invoke() { (trackingInvocation ?? onInvoke)() }
}
