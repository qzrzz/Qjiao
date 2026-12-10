import AppKit
import Combine

/// 原生命令面板：筛选结果由模型缓存，键盘选择只更新两行，不重新评分整个项目。
final class CommandPalettePanelView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    override var isFlipped: Bool { true }
    private let model: CommandPaletteModel
    private let panel = NSView()
    private let shadowContainer = NSView()
    private let backgroundTint = NSView()
    private let material = NSVisualEffectView()
    private let searchGlass = NSGlassEffectView()
    private let searchContent = NSView()
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    private let scroll = NSScrollView()
    private let table = PaletteTableView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var subscriptions = Set<AnyCancellable>()
    private var commands: [PaletteCommand] = []
    private var rows: [Row] = []
    private var selection = 0
    private var updatingRows = false
    private var previousSelectedRow = -1
    var onDismiss: () -> Void = {}
    var selectedCommandID: String? { commands.indices.contains(selection) ? commands[selection].id : nil }

    private enum Row {
        case header(PaletteSection)
        case command(Int)
    }

    init(model: CommandPaletteModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 12
        panel.layer?.masksToBounds = true
        material.material = .popover
        material.blendingMode = .withinWindow
        material.state = .active
        panel.addSubview(material)
        backgroundTint.wantsLayer = true
        panel.addSubview(backgroundTint)
        searchGlass.cornerRadius = 8
        if #available(macOS 27.0, *) { searchGlass.effectIsInteractive = true }
        searchGlass.contentView = searchContent
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.contentTintColor = .secondaryLabelColor
        searchField.delegate = self
        searchField.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.usesSingleLineMode = true
        searchField.cell?.wraps = false
        searchField.cell?.isScrollable = true
        searchContent.addSubview(searchIcon)
        searchContent.addSubview(searchField)
        panel.addSubview(searchGlass)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("command"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(runClicked)
        table.focusRingType = .none
        table.allowsEmptySelection = true
        table.onHover = { [weak self] row in self?.selectRowFromPointer(row) }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        panel.addSubview(scroll)
        emptyLabel.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        panel.addSubview(emptyLabel)
        shadowContainer.wantsLayer = true
        shadowContainer.layer?.shadowOpacity = 0.3
        shadowContainer.layer?.shadowRadius = 28
        shadowContainer.layer?.shadowOffset = NSSize(width: 0, height: -10)
        shadowContainer.layer?.shadowColor = NSColor.black.cgColor
        shadowContainer.addSubview(panel)
        addSubview(shadowContainer)
        model.onChange = { [weak self] resetsSelection in self?.reloadResults(resetsSelection: resetsSelection) }
        Theme.changes.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.updateAppearance(needsMaterial: self?.material.isHidden == false) }
        }.store(in: &subscriptions)
        L10n.shared.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.localize() }
        }.store(in: &subscriptions)
        localize()
        updateAppearance(needsMaterial: false)
        reloadResults(resetsSelection: true)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateAppearance(needsMaterial: Bool) {
        material.isHidden = !needsMaterial
        panel.layer?.backgroundColor = Theme.background.cgColor
        backgroundTint.layer?.backgroundColor = Theme.background.cgColor
        panel.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        panel.layer?.borderWidth = 1
        table.reloadData()
    }

    func stop() { model.stop(); subscriptions.removeAll() }

    private func localize() {
        searchField.placeholderString = L10n.t("Search commands, files, and sessions…")
        searchField.setAccessibilityLabel(L10n.t("Search commands, files, and sessions…"))
        emptyLabel.stringValue = L10n.t("No matches")
        table.reloadData()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self.searchField)
            }
        }
    }

    override func layout() {
        super.layout()
        let width = min(560, max(0, bounds.width - 32))
        let tableHeight = rows.enumerated().reduce(CGFloat(0)) { total, item in total + height(for: item.element, at: item.offset) + 1 }
        let bodyHeight = commands.isEmpty ? 64 : min(322, tableHeight + 12)
        let height = min(max(0, bounds.height - 32), bodyHeight + 46)
        let y = min(110, max(16, bounds.height - height - 16))
        shadowContainer.frame = NSRect(x: (bounds.width - width) / 2, y: y, width: width, height: height)
        shadowContainer.layer?.shadowPath = CGPath(roundedRect: shadowContainer.bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
        panel.frame = shadowContainer.bounds
        material.frame = panel.bounds
        backgroundTint.frame = panel.bounds
        // panel 自身使用未翻转坐标，搜索栏固定在顶部，结果列表在其下方。
        searchGlass.frame = NSRect(x: 6, y: max(0, height - 40), width: max(0, width - 12), height: 34)
        searchIcon.frame = NSRect(x: 8, y: 10, width: 14, height: 14)
        searchField.frame = NSRect(x: 30, y: 6, width: max(0, width - 60), height: 22)
        scroll.frame = NSRect(x: 6, y: 6, width: max(0, width - 12), height: max(0, height - 52))
        emptyLabel.frame = NSRect(x: 12, y: 20, width: max(0, width - 24), height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.15).setFill()
        bounds.fill()
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: .arrow)
    }
    override func mouseDown(with event: NSEvent) {
        if !shadowContainer.frame.contains(convert(event.locationInWindow, from: nil)) { onDismiss() }
    }

    private func reloadResults(resetsSelection: Bool) {
        let selectedID = resetsSelection ? nil : selectedCommandID
        commands = model.items
        selection = selectedID.flatMap { id in commands.firstIndex { $0.id == id } } ?? 0
        rows = []
        for (index, command) in commands.enumerated() {
            if index == 0 || commands[index - 1].section != command.section { rows.append(.header(command.section)) }
            rows.append(.command(index))
        }
        updatingRows = true
        table.reloadData()
        updateSelectedRow(scrollIntoView: true)
        previousSelectedRow = table.selectedRow
        updatingRows = false
        emptyLabel.isHidden = !commands.isEmpty
        scroll.isHidden = commands.isEmpty
        needsLayout = true
    }

    private func updateSelectedRow(scrollIntoView: Bool) {
        guard let row = rows.firstIndex(where: { if case .command(let index) = $0 { return index == selection }; return false }) else {
            table.deselectAll(nil)
            return
        }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if scrollIntoView { table.scrollRowToVisible(row) }
    }

    private func moveSelection(_ delta: Int) {
        guard !commands.isEmpty else { return }
        selection = (selection + delta + commands.count) % commands.count
        updateSelectedRow(scrollIntoView: true)
    }

    private func selectRowFromPointer(_ row: Int) {
        guard rows.indices.contains(row), case .command(let index) = rows[row], index != selection else { return }
        selection = index
        updateSelectedRow(scrollIntoView: false)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }; return false
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .command = rows[row] { return true }; return false
    }
    private func height(for row: Row, at index: Int) -> CGFloat {
        if case .header = row { return index == 0 ? 20 : 26 }; return 30
    }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { height(for: rows[row], at: row) }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { PaletteTableRowView() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let section):
            let id = NSUserInterfaceItemIdentifier("section")
            let label = (table.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            label.identifier = id
            label.stringValue = section.title.uppercased()
            label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            label.textColor = .tertiaryLabelColor
            return label
        case .command(let index):
            let id = NSUserInterfaceItemIdentifier("result")
            let cell = (table.makeView(withIdentifier: id, owner: self) as? PaletteCellView) ?? PaletteCellView()
            cell.identifier = id
            cell.configure(commands[index], title: model.attributedTitle(commands[index], isSelected: index == selection), selected: index == selection)
            return cell
        }
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingRows, rows.indices.contains(table.selectedRow), case .command(let index) = rows[table.selectedRow] else { return }
        selection = index
        let changed = [previousSelectedRow, table.selectedRow].filter { rows.indices.contains($0) }
        previousSelectedRow = table.selectedRow
        table.reloadData(forRowIndexes: IndexSet(changed), columnIndexes: IndexSet(integer: 0))
    }

    func controlTextDidChange(_ notification: Notification) { model.setQuery(searchField.stringValue) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): moveSelection(1)
        case #selector(NSResponder.moveUp(_:)): moveSelection(-1)
        case #selector(NSResponder.insertNewline(_:)): runSelected()
        case #selector(NSResponder.cancelOperation(_:)):
            if model.query.isEmpty { onDismiss() }
            else { searchField.stringValue = ""; searchField.currentEditor()?.string = ""; model.setQuery("") }
        default: return false
        }
        return true
    }
    @objc private func runClicked() {
        guard rows.indices.contains(table.clickedRow), case .command(let index) = rows[table.clickedRow] else { return }
        selection = index
        runSelected()
    }
    private func runSelected() {
        guard commands.indices.contains(selection) else { return }
        let action = commands[selection].action
        onDismiss()
        action()
    }
}

/// 只处理真实 mouseMoved，不在筛选结果重排产生的 mouseEntered 中覆盖键盘选择。
private final class PaletteTableView: NSTableView {
    var onHover: ((Int) -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        onHover?(row(at: convert(event.locationInWindow, from: nil)))
    }
}
private final class PaletteTableRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 0), xRadius: 6, yRadius: 6).fill()
    }
}
private final class PaletteCellView: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let shortcut = NSTextField(labelWithString: "")
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textField = title
        imageView = icon
        for child in [icon, title, subtitle, shortcut] { addSubview(child) }
        for label in [title, subtitle, shortcut] {
            label.usesSingleLineMode = true
            label.maximumNumberOfLines = 1
        }
        title.lineBreakMode = .byTruncatingTail
        subtitle.lineBreakMode = .byTruncatingMiddle
        subtitle.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        shortcut.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        subtitle.textColor = .tertiaryLabelColor
        shortcut.textColor = .tertiaryLabelColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ command: PaletteCommand, title: NSAttributedString, selected: Bool) {
        icon.image = NSImage(systemSymbolName: command.systemImage, accessibilityDescription: nil)
        icon.contentTintColor = selected ? Theme.cursor : .secondaryLabelColor
        self.title.attributedStringValue = title
        subtitle.stringValue = command.subtitle ?? ""
        shortcut.stringValue = command.shortcut ?? ""
        setAccessibilityLabel([command.title, command.subtitle, command.shortcut].compactMap { $0 }.joined(separator: " "))
        needsLayout = true
    }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 9, y: 8, width: 16, height: 14)
        let shortcutWidth = shortcut.stringValue.isEmpty ? 0 : shortcut.fittingSize.width
        shortcut.frame = NSRect(x: max(34, bounds.width - shortcutWidth - 9), y: 7, width: shortcutWidth, height: 16)
        let available = max(0, bounds.width - shortcutWidth - 55)
        let titleWidth = min(title.fittingSize.width, available)
        title.frame = NSRect(x: 34, y: 6, width: titleWidth, height: 18)
        subtitle.frame = NSRect(x: 40 + titleWidth, y: 7, width: max(0, available - titleWidth - 6), height: 16)
    }
}
