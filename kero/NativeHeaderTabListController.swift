import AppKit
import Combine

/// 原生标签总览。只为进入可见范围的终端读取目录、内存及运行时间。
final class NativeHeaderTabListController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let project: Project
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let heading = NSTextField(labelWithString: "")
    private var details: [UUID: TerminalSession.TabListDetails] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var subscriptions = Set<AnyCancellable>()
    private var timer: Timer?
    var onSelect: (UUID) -> Void = { _ in }
    var onClose: () -> Void = {}

    init(project: Project) { self.project = project; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let body = NSView()
        view = body
        heading.stringValue = L10n.t("Tabs")
        heading.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        heading.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(heading)
        let column = NSTableColumn(identifier: .init("tabs"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(selectRow)
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(scroll)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 12),
            heading.topAnchor.constraint(equalTo: body.topAnchor, constant: 8),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -8),
        ])
        resize()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        project.$tabs.dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.reload() }
        }.store(in: &subscriptions)
        let update = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            assumeMainActor { self?.refreshVisibleRows() }
        }
        RunLoop.main.add(update, forMode: .common)
        timer = update
        refreshVisibleRows()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        timer?.invalidate()
        timer = nil
        subscriptions.removeAll()
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        onClose()
    }

    private func resize() {
        // Above six rows, keep the popover compact and scroll the remainder.
        let rows = project.tabs.prefix(6).reduce(CGFloat(0)) { $0 + rowHeight($1) + 2 }
        preferredContentSize = NSSize(width: 440, height: 46 + rows)
    }

    private func reload() { table.reloadData(); resize() }
    func numberOfRows(in tableView: NSTableView) -> Int { project.tabs.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { rowHeight(project.tabs[row]) }

    private func rowHeight(_ tab: PaneTab) -> CGFloat {
        let terminal: CGFloat = if case .session? = tab.focusedContent { 29 } else { 0 }
        return 29 + terminal + (tab.allPanes.count > 1 ? 14 : 0)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard project.tabs.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("tab-list-row")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? HeaderTabListRow) ?? HeaderTabListRow()
        cell.identifier = id
        update(cell, row: row)
        return cell
    }

    private func update(_ cell: HeaderTabListRow, row: Int) {
        guard project.tabs.indices.contains(row) else { return }
        let tab = project.tabs[row]
        let selected = tab.id == (project.chromeSelectedTabID ?? project.selectedTabID)
        var summary: String?
        if case .session(let session) = tab.focusedContent {
            if let detail = details[session.id] {
                summary = "\(detail.directory)\n\(detail.memoryLabel)   •   \(session.runningDurationLabel(at: Date()))"
            } else {
                summary = L10n.t("Loading terminal details…")
                loadDetails(for: session)
            }
        }
        cell.configure(tab: tab, selected: selected, summary: summary)
    }

    private func loadDetails(for session: TerminalSession) {
        let id = session.id
        guard tasks[id] == nil else { return }
        let pid = session.shellPid
        let directory = session.tabListFallbackDirectory
        tasks[id] = Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                TerminalSession.loadTabListDetails(shellPid: pid, fallbackDirectory: directory)
            }.value
            guard !Task.isCancelled, let self else { return }
            details[id] = result
            tasks[id] = nil
            refreshVisibleRows()
        }
    }

    private func refreshVisibleRows() {
        table.enumerateAvailableRowViews { _, row in
            if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? HeaderTabListRow {
                update(cell, row: row)
            }
        }
    }

    @objc private func selectRow() {
        let row = table.clickedRow
        guard project.tabs.indices.contains(row) else { return }
        onSelect(project.tabs[row].id)
    }
}

private final class HeaderTabListRow: NSView {
    private let icon = NSImageView()
    private let fileIcon = NativeMaterialFileIconView()
    private let appIcon = NativeTerminalAppIconView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let paneCount = NSTextField(labelWithString: "")
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 7
        title.font = SidebarTypography.bodyNSFont
        title.lineBreakMode = .byTruncatingTail
        detail.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        detail.textColor = .secondaryLabelColor
        detail.maximumNumberOfLines = 2
        detail.lineBreakMode = .byTruncatingMiddle
        paneCount.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        paneCount.textColor = .tertiaryLabelColor
        icon.imageScaling = .scaleProportionallyDown
        [icon, fileIcon, appIcon, title, detail, paneCount].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(tab: PaneTab, selected: Bool, summary: String?) {
        let content = tab.focusedContent
        title.stringValue = tab.displayTitle ?? L10n.t("Untitled Tab")
        title.toolTip = title.stringValue
        title.textColor = selected ? .labelColor : .secondaryLabelColor
        detail.stringValue = summary ?? ""
        detail.isHidden = summary == nil
        let count = tab.allPanes.count
        paneCount.stringValue = count > 1 ? L10n.format("%d panes", count) : ""
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = selected ? NSColor.labelColor.withAlphaComponent(0.10).cgColor : nil
        }
        icon.isHidden = true
        appIcon.isHidden = true
        fileIcon.isHidden = true
        if case .session(let session)? = content, let source = session.foregroundAppIcon {
            appIcon.configure(source: source, size: 16, isSelected: selected, isDark: dark)
            appIcon.isHidden = false
        } else if let name = content?.materialFileName {
            fileIcon.configure(fileName: name, isDirectory: false, isExpanded: false, isRoot: false, size: 16, isDark: dark)
            fileIcon.isHidden = false
        } else {
            if case .browser(let browser)? = content { icon.image = browser.favicon }
            else { icon.image = nil }
            icon.image = icon.image ?? NSImage(systemSymbolName: content?.systemImage ?? "terminal", accessibilityDescription: nil)
            icon.contentTintColor = selected ? Theme.cursor : Theme.secondaryForeground
            icon.isHidden = false
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        for view in [icon, appIcon, fileIcon] { view.frame = NSRect(x: 8, y: 5, width: 16, height: 16) }
        let width = max(0, bounds.width - 40)
        title.frame = NSRect(x: 32, y: 4, width: width, height: 18)
        detail.frame = NSRect(x: 32, y: 23, width: width, height: 28)
        paneCount.frame = NSRect(x: 32, y: detail.isHidden ? 24 : 52, width: width, height: 13)
    }
}
