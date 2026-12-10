import AppKit

/// 工具入口沿用单层原生液态玻璃；下拉菜单直接使用 AppKit。
final class SidebarToolsView: NSView {
    private let container = NSGlassEffectContainerView()
    private let content = NSView()
    private var groups: [SidebarToolButtonView] = []
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        container.spacing = 6
        container.contentView = content
        addSubview(container)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ data: [SidebarToolGroup]) {
        while groups.count > data.count { groups.removeLast().removeFromSuperview() }
        while groups.count < data.count {
            let view = SidebarToolButtonView()
            groups.append(view)
            content.addSubview(view)
        }
        for (view, group) in zip(groups, data) { view.configure(group) }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        // 外层 Table 已有左右 6pt 留白，此处再缩进 6pt 即对齐头区 12pt 边距。
        container.frame = bounds.insetBy(dx: 6, dy: 5)
        content.frame = container.bounds
        let width = max(0, (content.bounds.width - CGFloat(max(0, groups.count - 1)) * 6) / CGFloat(max(1, groups.count)))
        for (index, group) in groups.enumerated() { group.frame = NSRect(x: CGFloat(index) * (width + 6), y: 0, width: width, height: content.bounds.height) }
    }
}

final class SidebarToolButtonView: NSView {
    private let glass = NSGlassEffectView()
    private let content = NSView()
    private let open = InfoTrackedButton()
    private let choose = InfoTrackedButton()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let divider = NSView()
    private let arrow = NSImageView()
    private var group: SidebarToolGroup?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        glass.cornerRadius = 8
        if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
        glass.contentView = content
        addSubview(glass)
        divider.wantsLayer = true
        open.title = ""
        choose.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .regular))
        choose.onInvoke = { [weak self] in self?.showMenu() }
        arrow.image = NSImage(systemSymbolName: "arrow.up.forward", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        arrow.imageScaling = .scaleProportionallyDown
        title.usesSingleLineMode = true
        title.lineBreakMode = .byTruncatingTail
        for child in [icon, title, open, divider, choose, arrow] { content.addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ group: SidebarToolGroup) {
        self.group = group
        let selected = group.choices.first { $0.selected } ?? group.choices.first
        title.stringValue = selected?.name ?? ""
        title.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .medium)
        title.textColor = Theme.foreground
        icon.image = selected?.icon
        icon.contentTintColor = Theme.foreground
        arrow.contentTintColor = Theme.foreground
        open.isEnabled = group.enabled
        open.onInvoke = selected?.open ?? {}
        open.toolTip = L10n.format("Open in %@", selected?.name ?? "")
        open.setAccessibilityLabel(open.toolTip)
        choose.toolTip = group.title
        choose.setAccessibilityLabel(group.title)
        choose.isHidden = group.choices.count <= 1
        divider.isHidden = choose.isHidden
        arrow.isHidden = !choose.isHidden
        refreshGlass()
        needsLayout = true
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshGlass() }
    private func refreshGlass() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        glass.tintColor = NSColor.white.withAlphaComponent(dark ? 0.16 : 0.28)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            divider.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
        }
    }
    override func layout() {
        super.layout()
        glass.frame = bounds
        content.frame = glass.bounds
        icon.frame = NSRect(x: 6, y: (bounds.height - 16) / 2, width: 16, height: 16)
        let reserve: CGFloat = 20
        let titleHeight = ceil((title.cell?.cellSize ?? title.intrinsicContentSize).height)
        title.frame = NSRect(x: 26, y: floor((bounds.height - titleHeight) / 2), width: max(0, bounds.width - 26 - reserve), height: titleHeight)
        open.frame = NSRect(x: 0, y: 0, width: max(0, bounds.width - (choose.isHidden ? 0 : 20)), height: bounds.height)
        choose.frame = NSRect(x: max(0, bounds.width - 18), y: 0, width: 18, height: bounds.height)
        arrow.frame = NSRect(x: max(0, bounds.width - 17), y: (bounds.height - 14) / 2, width: 14, height: 14)
        divider.frame = NSRect(x: max(0, bounds.width - 20), y: floor((bounds.height - 14) / 2), width: 1, height: 14)
    }
    func makeMenu() -> NSMenu? {
        guard let group else { return nil }
        let menu = NSMenu()
        let hasUnsectioned = group.choices.contains { $0.section == nil }
        var emittedSections = Set<String>()
        for choice in group.choices {
            if let section = choice.section, hasUnsectioned, emittedSections.insert(section).inserted {
                menu.addItem(NSMenuItem.sectionHeader(title: section))
            }
            let item = NativeMenuAction.item(title: choice.name, checked: choice.selected, action: choice.open)
            item.image = choice.icon
            if #available(macOS 27.0, *) {
                item.preferredImageVisibility = .visible
            }
            menu.addItem(item)
        }
        return menu
    }
    private func showMenu() { makeMenu()?.popUp(positioning: nil, at: NSPoint(x: choose.frame.minX, y: bounds.height + 2), in: self) }
}
