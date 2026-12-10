import AppKit

final class FilesFindResultsView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    enum Entry {
        case file(FileSearchResult)
        case match(FileSearchResult, MatchItem)

        var file: FileSearchResult {
            switch self {
            case .file(let file), .match(let file, _): file
            }
        }

        var match: MatchItem? {
            guard case .match(_, let match) = self else { return nil }
            return match
        }

        var id: AnyHashable {
            if let match { return AnyHashable(match.id) }
            return AnyHashable(file.path)
        }
    }

    private let table = MatchTable()
    private let column = NSTableColumn(identifier: .init("search-result"))
    private var entries: [Entry] = []
    private var canReplace = false
    var onOpen: (Entry) -> Void = { _ in }
    var onExpand: (FileSearchResult) -> Void = { _ in }
    var onReplace: (Entry) -> Void = { _ in }
    var onDismiss: (Entry) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 25
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.openActionForRow = { [weak self] row in
            guard let self, entries.indices.contains(row) else { return nil }
            let entry = entries[row]
            return { [weak self] in self?.onOpen(entry) }
        }
        table.menuForRow = { [weak self] row in self?.makeMenu(row: row) }
        documentView = table
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        column.width = contentSize.width
    }

    func display(_ files: [FileSearchResult], canReplace: Bool) {
        let selected = entries.indices.contains(table.selectedRow) ? entries[table.selectedRow].id : nil
        let firstVisible = table.rows(in: table.visibleRect).location
        let anchor = entries.indices.contains(firstVisible) ? entries[firstVisible].id : nil
        let offset = anchor.map { _ in table.visibleRect.minY - table.rect(ofRow: firstVisible).minY } ?? 0
        entries.removeAll(keepingCapacity: true)
        for file in files {
            entries.append(.file(file))
            if file.isExpanded { entries.append(contentsOf: file.matches.map { .match(file, $0) }) }
        }
        self.canReplace = canReplace
        table.reloadData()
        if let selected, let row = entries.firstIndex(where: { $0.id == selected }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else { table.deselectAll(nil) }
        if let anchor, let row = entries.firstIndex(where: { $0.id == anchor }) {
            let y = table.rect(ofRow: row).minY + offset
            contentView.scroll(to: NSPoint(x: 0, y: y))
            reflectScrolledClipView(contentView)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("files-find-result")
        let view = tableView.makeView(withIdentifier: identifier, owner: nil) as? FilesFindResultCell ?? FilesFindResultCell()
        view.identifier = identifier
        let entry = entries[row]
        view.configure(entry: entry, canReplace: canReplace)
        view.onExpand = { [weak self] in self?.onExpand(entry.file) }
        view.onReplace = { [weak self] in self?.onReplace(entry) }
        view.onDismiss = { [weak self] in self?.onDismiss(entry) }
        return view
    }

    private func makeMenu(row: Int) -> NSMenu? {
        guard entries.indices.contains(row) else { return nil }
        let entry = entries[row]
        let menu = NSMenu()
        menu.addItem(NativeMenuAction.item(title: L10n.t("Open")) { [weak self] in self?.onOpen(entry) })
        if canReplace {
            menu.addItem(NativeMenuAction.item(title: L10n.t(entry.match == nil ? "Replace All in File" : "Replace Match")) { [weak self] in
                self?.onReplace(entry)
            })
        }
        if entry.match != nil {
            menu.addItem(NativeMenuAction.item(title: L10n.t("Dismiss Match")) { [weak self] in self?.onDismiss(entry) })
        } else {
            menu.addItem(NativeMenuAction.item(title: L10n.t(entry.file.isExpanded ? "Collapse" : "Expand")) { [weak self] in
                self?.onExpand(entry.file)
            })
        }
        return menu
    }
}

private final class MatchTable: NSTableView {
    var openActionForRow: (Int) -> (() -> Void)? = { _ in nil }
    var menuForRow: (Int) -> NSMenu? = { _ in nil }

    override func mouseDown(with event: NSEvent) {
        let action = event.clickCount == 1 && !event.modifierFlags.contains(.control)
            ? openActionForRow(row(at: convert(event.locationInWindow, from: nil))) : nil
        super.mouseDown(with: event)
        action?()
    }

    override func keyDown(with event: NSEvent) {
        if selectedRow >= 0, event.keyCode == 36 || event.keyCode == 76 { openActionForRow(selectedRow)?() }
        else { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow(row(at: convert(event.locationInWindow, from: nil)))
    }
}

private final class FilesFindResultCell: NSTableCellView {
    private let disclosure = NativeSidebarButton()
    private let replace = NativeSidebarButton()
    private let dismiss = NativeSidebarButton()
    private let fileIcon = NativeMaterialFileIconView()
    private let primary = NSTextField(labelWithString: "")
    private let secondary = NSTextField(labelWithString: "")
    private let number = NSTextField(labelWithString: "")
    private var entry: FilesFindResultsView.Entry?
    private var canReplace = false
    private var hovering = false
    private var tracking: NSTrackingArea?

    var onExpand: () -> Void = {}
    var onReplace: () -> Void = {}
    var onDismiss: () -> Void = {}

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for label in [primary, secondary, number] {
            label.usesSingleLineMode = true
            label.isSelectable = false
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        secondary.textColor = .secondaryLabelColor
        secondary.lineBreakMode = .byTruncatingMiddle
        number.alignment = .right
        number.textColor = .secondaryLabelColor
        number.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        for view in [fileIcon, disclosure, replace, dismiss] { addSubview(view) }
        disclosure.onInvoke = { [weak self] in self?.onExpand() }
        replace.onInvoke = { [weak self] in self?.onReplace() }
        dismiss.onInvoke = { [weak self] in self?.onDismiss() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(entry: FilesFindResultsView.Entry, canReplace: Bool) {
        self.entry = entry
        self.canReplace = canReplace
        needsLayout = true
        updateContent()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateContent()
    }

    private func updateContent() {
        guard let entry else { return }
        let file = entry.file
        let match = entry.match
        fileIcon.isHidden = match != nil
        disclosure.isHidden = match != nil
        secondary.isHidden = match != nil
        if let match {
            number.stringValue = String(match.lineNumber)
            let normal = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            let strong = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
            let line = NSMutableAttributedString(string: match.previewPrefix + match.matchedText + match.previewSuffix,
                                                 attributes: [.font: normal, .foregroundColor: NSColor.labelColor])
            let range = NSRange(location: match.previewPrefix.utf16.count, length: match.matchedText.utf16.count)
            line.addAttributes([.font: strong, .backgroundColor: Theme.accent.withAlphaComponent(0.32)], range: range)
            primary.attributedStringValue = line
            toolTip = match.lineContent
            setAccessibilityLabel(L10n.format("Line %lld, %@", Int64(match.lineNumber), match.lineContent))
        } else {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            fileIcon.configure(fileName: file.fileName, isDirectory: false, isExpanded: false, isRoot: false, size: 14, isDark: dark)
            disclosure.configure(file.isExpanded ? "chevron.down" : "chevron.right", label: L10n.t(file.isExpanded ? "Collapse" : "Expand"))
            primary.font = .systemFont(ofSize: 12, weight: .semibold)
            primary.textColor = .labelColor
            primary.stringValue = file.fileName
            secondary.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            secondary.stringValue = file.relativePath
            number.stringValue = String(file.matches.count)
            toolTip = file.relativePath
            setAccessibilityLabel(file.relativePath)
        }
        replace.configure(match == nil ? "line.3.crossed.swirl.arrow.triangle.forward" : "checkmark",
                          label: L10n.t(match == nil ? "Replace All in File" : "Replace Match"))
        dismiss.configure("xmark", label: L10n.t("Dismiss Match"))
        setButtonsVisible()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(next)
        tracking = next
        let point = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }
        hovering = point.map { bounds.contains($0) && visibleRect.contains($0) } ?? false
        setButtonsVisible()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; setButtonsVisible() }
    override func mouseExited(with event: NSEvent) { hovering = false; setButtonsVisible() }

    private func setButtonsVisible() {
        let hideReplace = !hovering || !canReplace
        let hideDismiss = !hovering || entry?.match == nil
        if replace.isHidden != hideReplace || dismiss.isHidden != hideDismiss {
            replace.isHidden = hideReplace
            dismiss.isHidden = hideDismiss
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let match = entry?.match != nil
        var trailing = bounds.width - 6
        for button in [dismiss, replace] where !button.isHidden {
            trailing -= 21
            button.frame = NSRect(x: trailing, y: (height - 21) / 2, width: 21, height: 21)
        }
        if match {
            let width = max(28, number.intrinsicContentSize.width + 3)
            number.frame = NSRect(x: 17, y: 5, width: width, height: 17)
            let x = 17 + width + 7
            primary.frame = NSRect(x: x, y: 4, width: max(0, trailing - x), height: 17)
        } else {
            disclosure.frame = NSRect(x: 4, y: (height - 20) / 2, width: 20, height: 20)
            fileIcon.frame = NSRect(x: 27, y: (height - 14) / 2, width: 14, height: 14)
            let countWidth = max(20, number.intrinsicContentSize.width + 2)
            trailing -= countWidth
            number.frame = NSRect(x: trailing, y: 5, width: countWidth, height: 17)
            let width = min(max(0, (trailing - 47) * 0.72), primary.intrinsicContentSize.width + 2)
            primary.frame = NSRect(x: 46, y: 4, width: width, height: 18)
            let x = 46 + width + 5
            secondary.frame = NSRect(x: x, y: 5, width: max(0, trailing - x - 3), height: 17)
        }
    }
}
