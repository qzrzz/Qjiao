import AppKit

final class SessionInfoProcessView: NSView {
    private let dot = NSView()
    private let name = NSTextField(labelWithString: "")
    private let pid = NSTextField(labelWithString: "")
    private let usage = NSTextField(labelWithString: "")
    private let terminate = InfoTrackedButton()
    private var item: SessionInfoProcessItem?
    private var hovered = false
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 2.5
        dot.layer?.backgroundColor = NSColor(srgbRed: 0.25, green: 0.73, blue: 0.31, alpha: 1).cgColor
        terminate.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        for label in [name, pid, usage] { label.usesSingleLineMode = true; label.lineBreakMode = .byTruncatingTail }
        for child in [dot, name, pid, usage, terminate] { addSubview(child) }
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ item: SessionInfoProcessItem) {
        self.item = item
        name.stringValue = item.data.name
        pid.stringValue = String(item.data.pid)
        usage.stringValue = String(format: "%.0f%% · %@", item.data.cpu, item.data.memoryLabel)
        name.toolTip = item.data.executable
        name.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .regular)
        for field in [pid, usage] { field.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular) }
        name.textColor = .secondaryLabelColor
        pid.textColor = .secondaryLabelColor
        usage.textColor = .tertiaryLabelColor
        terminate.toolTip = L10n.t("Terminate Process")
        terminate.setAccessibilityLabel(terminate.toolTip)
        terminate.onInvoke = { item.kill(false) }
        setAccessibilityLabel("\(item.data.name), \(item.data.pid), \(usage.stringValue)")
        updateHover()
        needsLayout = true
    }
    override func layout() {
        super.layout()
        dot.frame = NSRect(x: 8, y: (bounds.height - 5) / 2, width: 5, height: 5)
        let tailWidth = hovered ? 16 : min(usage.fittingSize.width, bounds.width * 0.4)
        usage.frame = NSRect(x: max(20, bounds.width - 8 - tailWidth), y: 3, width: tailWidth, height: max(0, bounds.height - 6))
        terminate.frame = NSRect(x: max(20, bounds.width - 24), y: (bounds.height - 16) / 2, width: 16, height: 16)
        let pidWidth = pid.fittingSize.width
        let nameWidth = min(name.fittingSize.width, max(0, usage.frame.minX - 27 - pidWidth - 7))
        name.frame = NSRect(x: 20, y: 3, width: nameWidth, height: max(0, bounds.height - 6))
        pid.frame = NSRect(x: name.frame.maxX + 7, y: 3, width: pidWidth, height: max(0, bounds.height - 6))
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateHover() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateHover() }
    private func updateHover() {
        usage.isHidden = hovered
        terminate.isHidden = !hovered
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(hovered ? 0.05 : 0).cgColor
        needsLayout = true
    }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }
    func makeMenu() -> NSMenu? {
        guard let item else { return nil }
        let menu = NSMenu()
        menu.addItem(NativeMenuAction.item(title: L10n.t("Terminate")) { item.kill(false) })
        menu.addItem(NativeMenuAction.item(title: L10n.t("Force Kill")) { item.kill(true) })
        menu.addItem(.separator())
        menu.addItem(NativeMenuAction.item(title: L10n.t("Copy PID")) { item.copy(String(item.data.pid)) })
        menu.addItem(NativeMenuAction.item(title: L10n.t("Copy Executable Path")) { item.copy(item.data.executable) })
        return menu
    }
}

/// AppKit 跟踪鼠标期间也可能刷新模型，按下时先冻结动作。
final class InfoTrackedButton: NSButton {
    var onInvoke: () -> Void = {}
    private var trackingInvocation: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        contentTintColor = .secondaryLabelColor
        target = self
        action = #selector(invoke)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseDown(with event: NSEvent) {
        trackingInvocation = onInvoke
        defer { trackingInvocation = nil }
        super.mouseDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu(for: event) }
    @objc private func invoke() { (trackingInvocation ?? onInvoke)() }
}
