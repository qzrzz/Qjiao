import AppKit

final class SessionInfoPortView: NSView {
    private let open = InfoTrackedButton()
    private let icon = NSImageView(image: NSImage(systemSymbolName: "network", accessibilityDescription: nil)!)
    private let port = NSTextField(labelWithString: "")
    private let process = NSTextField(labelWithString: "")
    private let arrow = NSImageView(image: NSImage(systemSymbolName: "arrow.up.forward", accessibilityDescription: nil)!)
    private var item: SessionInfoPortItem?
    private var hovered = false
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        for label in [port, process] { label.usesSingleLineMode = true; label.lineBreakMode = .byTruncatingTail }
        for child in [icon, port, process, arrow, open] { addSubview(child) }
        icon.contentTintColor = .init(srgbRed: 0.35, green: 0.65, blue: 1, alpha: 1)
        arrow.contentTintColor = .tertiaryLabelColor
        open.title = ""
        open.image = nil
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ item: SessionInfoPortItem) {
        self.item = item
        port.stringValue = String(item.data.port)
        process.stringValue = item.data.processName
        port.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .medium)
        process.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
        port.textColor = .secondaryLabelColor
        process.textColor = .tertiaryLabelColor
        toolTip = L10n.format("Open http://localhost:%d in browser", item.data.port)
        open.setAccessibilityLabel(toolTip)
        open.onInvoke = item.open
        updateHover()
        needsLayout = true
    }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 8, y: (bounds.height - 12) / 2, width: 12, height: 12)
        port.frame = NSRect(x: 27, y: 3, width: port.fittingSize.width, height: max(0, bounds.height - 6))
        process.frame = NSRect(x: port.frame.maxX + 7, y: 3, width: max(0, bounds.width - port.frame.maxX - 37), height: max(0, bounds.height - 6))
        arrow.frame = NSRect(x: max(0, bounds.width - 20), y: (bounds.height - 12) / 2, width: 12, height: 12)
        open.frame = bounds
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateHover() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateHover() }
    private func updateHover() { arrow.isHidden = !hovered; layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(hovered ? 0.05 : 0).cgColor }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }
    func makeMenu() -> NSMenu? {
        guard let item else { return nil }
        let menu = NSMenu()
        menu.addItem(NativeMenuAction.item(title: L10n.t("Open in Browser"), action: item.open))
        menu.addItem(NativeMenuAction.item(title: L10n.t("Copy URL")) { item.copy("http://localhost:\(item.data.port)") })
        menu.addItem(.separator())
        menu.addItem(NativeMenuAction.item(title: L10n.format("Kill Process (%@)", item.data.processName)) { item.kill(false) })
        return menu
    }
    // 覆盖透明按钮的右键入口，菜单固定绑定当前行。
    override func rightMouseDown(with event: NSEvent) {
        if let menu = makeMenu() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}
