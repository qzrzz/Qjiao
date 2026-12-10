import AppKit

final class SystemReachabilityHeaderView: NSView {
    private let title = SystemPanelTypography.label(size: 10.5, weight: .semibold)
    private let refresh = SystemPanelTypography.button(symbol: "arrow.clockwise", title: "Refresh all sites", target: nil, action: nil)
    private let add = SystemPanelTypography.button(symbol: "plus", title: "Add site", target: nil, action: nil)
    private let interval = NSPopUpButton(frame: .zero, pullsDown: true)
    private var actions = SystemPanelActions()
    private var menuKey = ""
    var onAdd: () -> Void = {}
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        refresh.target = self
        refresh.action = #selector(refreshNow)
        add.target = self
        add.action = #selector(addNow)
        interval.isBordered = false
        interval.controlSize = .mini
        interval.toolTip = L10n.t("Sampling interval")
        interval.setAccessibilityLabel(L10n.t("Sampling interval"))
        for child in [title, refresh, add, interval] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ data: SystemPanelData, actions: SystemPanelActions) {
        self.actions = actions
        title.stringValue = L10n.t("Reachability")
        title.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .semibold)
        title.textColor = .secondaryLabelColor
        refresh.isEnabled = data.interval != .off
        refresh.toolTip = L10n.t("Refresh all sites")
        add.toolTip = L10n.t("Add site")
        interval.toolTip = L10n.t("Sampling interval")
        interval.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .regular)
        let key = data.interval.rawValue + "|" + L10n.t("Off") + "|" + L10n.t("%@ (Default)")
        // 普通采样不重建正在展开的菜单，动作读取最新的面板目标。
        if key != menuKey {
            menuKey = key
            interval.removeAllItems()
            interval.addItem(withTitle: data.interval == .off ? L10n.t("Off") : data.interval.title)
            interval.menu?.autoenablesItems = false
            for value in ReachabilityInterval.allCases {
                let label = value == .off ? L10n.t("Off") : value.title
                let text = value == .default ? L10n.format("%@ (Default)", label) : label
                let item = SystemSiteMenuAction.item(text, checked: value == data.interval) { [weak self] in self?.actions.setInterval(value) }
                interval.menu?.addItem(item)
            }
            interval.selectItem(at: 0)
        }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let width = interval.fittingSize.width
        interval.frame = NSRect(x: max(0, bounds.width - width), y: 0, width: width, height: bounds.height)
        add.frame = NSRect(x: max(0, interval.frame.minX - 20), y: 0, width: 16, height: bounds.height)
        refresh.frame = NSRect(x: max(0, add.frame.minX - 20), y: 0, width: 16, height: bounds.height)
        title.frame = NSRect(x: 0, y: 0, width: max(0, refresh.frame.minX - 4), height: bounds.height)
    }
    @objc private func refreshNow() { actions.probeAll() }
    @objc private func addNow() { onAdd() }
}
