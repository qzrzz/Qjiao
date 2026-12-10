import AppKit

/// 菜单记录点击时的站点，复用行之后仍操作原目标。
final class SystemSiteMenuAction: NSObject {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func invokeSiteAction() { run() }
    static func item(_ title: String, enabled: Bool = true, checked: Bool = false, action: @escaping () -> Void) -> NSMenuItem {
        let target = SystemSiteMenuAction(action)
        let item = NSMenuItem(title: L10n.t(title), action: #selector(SystemSiteMenuAction.invokeSiteAction), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        item.isEnabled = enabled
        item.state = checked ? .on : .off
        return item
    }
}

final class SystemSiteRowView: NSView {
    private let dot = NSView()
    private let name = SystemPanelTypography.label(size: 11)
    private let latency = SystemPanelTypography.label(size: 10.5, weight: .medium)
    private let chart = SystemReachabilityBarsView()
    private var item: SystemReachabilityItem?
    private var actions = SystemPanelActions()
    var edit: (SystemReachabilityItem) -> Void = { _ in }
    private var hovered = false
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 2.5
        for child in [dot, name, latency, chart] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ item: SystemReachabilityItem, data: SystemPanelData, actions: SystemPanelActions, edit: @escaping (SystemReachabilityItem) -> Void) {
        self.item = item
        self.actions = actions
        self.edit = edit
        name.stringValue = item.name
        name.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .semibold)
        latency.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .medium)
        latency.stringValue = data.latencyText(item.status, checking: data.probingSiteIDs.contains(item.id))
        latency.textColor = .secondaryLabelColor
        latency.alignment = .right
        dot.layer?.backgroundColor = (data.probingSiteIDs.contains(item.id) ? NSColor.secondaryLabelColor.withAlphaComponent(0.45) : data.statusColor(item.status)).cgColor
        chart.configure(item.history)
        toolTip = [item.name, item.url, item.method.rawValue, item.lastError].compactMap { $0 }.joined(separator: "\n")
        setAccessibilityLabel([item.name, latency.stringValue].joined(separator: ", "))
        updateHover()
        needsLayout = true
    }
    override func layout() {
        super.layout()
        dot.frame = NSRect(x: 2, y: (bounds.height - 5) / 2, width: 5, height: 5)
        let chartWidth = min(72, max(36, bounds.width * 0.38))
        chart.frame = NSRect(x: max(12, bounds.width - chartWidth), y: (bounds.height - 14) / 2, width: chartWidth, height: 14)
        let latencyWidth = max(36, latency.fittingSize.width)
        latency.frame = NSRect(x: max(12, chart.frame.minX - latencyWidth - 4), y: 0, width: latencyWidth, height: bounds.height)
        name.frame = NSRect(x: 13, y: 0, width: max(0, latency.frame.minX - 17), height: bounds.height)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateHover() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateHover() }
    private func updateHover() { layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(hovered ? 0.07 : 0).cgColor }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }
    func makeMenu() -> NSMenu? {
        guard let item else { return nil }
        let actions = actions
        let edit = edit
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(SystemSiteMenuAction.item("Delete") { actions.deleteSite(item.id) })
        menu.addItem(SystemSiteMenuAction.item("Edit") { edit(item) })
        menu.addItem(.separator())
        for method in ReachabilityHTTPMethod.allCases {
            menu.addItem(SystemSiteMenuAction.item(method.rawValue, checked: item.method == method) { actions.setMethod(item.id, method) })
        }
        menu.addItem(.separator())
        menu.addItem(SystemSiteMenuAction.item("Probe now") { actions.probeSite(item.id) })
        let error = item.lastError.flatMap { $0.isEmpty ? nil : $0 }
        menu.addItem(SystemSiteMenuAction.item("Copy error", enabled: error != nil) { if let error { actions.copyText(error) } })
        return menu
    }
}
