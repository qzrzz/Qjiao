import AppKit

/// 混合内容共用一张可复用表格，任务行持有两张原生卡片。
final class SessionInfoPanelView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let header = SessionInfoHeaderView()
    let table = InfoTableView()
    private let scroll = NSScrollView()
    private let dragBackground: NSView
    private var content = SessionInfoContent()
    private var rows: [Row] = []
    private var collapsed = Set<String>()
    private var lastCounts: [String: Int] = [:]
    private var lastRowHeight: CGFloat = -1
    private var lastWidth: CGFloat = -1
    private var textRows = IndexSet()
    var onVisibilityChanged: (Bool) -> Void = { _ in }
    var isPanelVisible: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
    override var isFlipped: Bool { true }
    private enum Row {
        case header(String, String, Int), agent(SessionInfoAgentData), tools([SidebarToolGroup])
        case tasks([NativeTaskItem]), process(SessionInfoProcessItem), port(SessionInfoPortItem), text(String, Bool)
        var identity: String {
            switch self {
            case .header(let id, _, _): return "header:" + id
            case .agent: return "agent"
            case .tools: return "tools"
            case .tasks(let tasks): return "tasks:" + tasks.map { $0.data.id }.joined(separator: "\u{0}")
            case .process(let item): return "process:\(item.data.pid)"
            case .port(let item): return "port:" + item.data.id
            case .text(let text, let warning): return "text:\(warning):" + text
            }
        }
        var reuseID: String {
            switch self {
            case .header: return "header"
            case .agent: return "agent"
            case .tools: return "tools"
            case .tasks: return "tasks"
            case .process: return "process"
            case .port: return "port"
            case .text: return "text"
            }
        }
    }
    init(dragBackground: NSView = NSView()) {
        self.dragBackground = dragBackground
        super.init(frame: .zero)
        addSubview(dragBackground)
        addSubview(header)
        table.addTableColumn(NSTableColumn(identifier: .init("info")))
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.selectionHighlightStyle = .none
        table.focusRingType = .none
        table.autoresizingMask = [.width]
        table.dataSource = self
        table.delegate = self
        table.onEmptyMouseDown = { [weak self] event in self?.dragBackground.mouseDown(with: event) }
        scroll.documentView = table
        scroll.drawsBackground = false
        // 与旧 Info 面板一致不显示指示器，滚轮仍由 NSScrollView 接收。
        scroll.hasVerticalScroller = false
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ content: SessionInfoContent) {
        self.content = content
        header.configure(content)
        rebuild()
        needsLayout = true
    }
    private func rebuild() {
        var next: [Row] = []
        if let agent = content.agent { next.append(.agent(agent)) }
        if !content.tools.isEmpty { next.append(.tools(content.tools)) }
        func section(id: String, title: String, count: Int, rows: [Row], initialEmptyCollapsed: Bool = false) {
            if let old = lastCounts[id], old != count {
                if count == 0 { collapsed.insert(id) }
                else if old == 0 { collapsed.remove(id) }
            } else if lastCounts[id] == nil && count == 0 && initialEmptyCollapsed { collapsed.insert(id) }
            lastCounts[id] = count
            next.append(.header(id, title, count))
            if !collapsed.contains(id) { next += rows }
        }
        let nextIDs = Set(content.tasks.map(\.id))
        for id in Array(lastCounts.keys) where !["processes", "ports"].contains(id) && !nextIDs.contains(id) { lastCounts[id] = 0; collapsed.insert(id) }
        for task in content.tasks {
            var taskRows: [Row] = []
            if let warning = task.warning { taskRows.append(.text(warning, true)) }
            if task.tasks.isEmpty { taskRows.append(.text(task.emptyText, false)) }
            for start in stride(from: 0, to: task.tasks.count, by: 2) { taskRows.append(.tasks(Array(task.tasks[start..<min(start + 2, task.tasks.count)]))) }
            section(id: task.id, title: task.title, count: task.tasks.count, rows: taskRows)
        }
        section(id: "processes", title: L10n.t("PROCESSES"), count: content.processes.count, rows: content.processes.isEmpty ? [.text(L10n.t("No running processes"), false)] : content.processes.map(Row.process), initialEmptyCollapsed: true)
        section(id: "ports", title: L10n.t("PORTS"), count: content.ports.count, rows: content.ports.isEmpty ? [.text(L10n.t("No listening ports"), false)] : content.ports.map(Row.port), initialEmptyCollapsed: true)
        let changed = rows.map(\.identity) != next.map(\.identity)
        rows = next
        textRows = IndexSet(rows.indices.filter { if case .text = rows[$0] { return true }; return false })
        let heightChanged = lastRowHeight != SidebarTypography.rowMinHeight
        lastRowHeight = SidebarTypography.rowMinHeight
        if changed { table.reloadData() }
        else {
            // 只更新可见行，进程采样和任务状态不重建整个表格。
            table.enumerateAvailableRowViews { [self] _, index in
                guard rows.indices.contains(index), let view = table.view(atColumn: 0, row: index, makeIfNecessary: false) else { return }
                configure(view, row: rows[index])
            }
        }
        if changed || heightChanged { table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count)) }
    }
    private func toggle(_ id: String) { if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }; rebuild() }
    override func layout() {
        super.layout()
        dragBackground.frame = bounds
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: header.preferredHeight)
        scroll.frame = NSRect(x: 6, y: header.frame.maxY, width: max(0, bounds.width - 12), height: max(0, bounds.height - header.frame.maxY))
        let width = scroll.contentSize.width
        if width != lastWidth {
            lastWidth = width
            table.tableColumns.first?.width = max(0, width)
            if !textRows.isEmpty { table.noteHeightOfRows(withIndexesChanged: textRows) }
        }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); onVisibilityChanged(isPanelVisible) }
    override func viewDidHide() { super.viewDidHide(); onVisibilityChanged(false) }
    override func viewDidUnhide() { super.viewDidUnhide(); onVisibilityChanged(isPanelVisible) }
    override func mouseDown(with event: NSEvent) { dragBackground.mouseDown(with: event) }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header: return SidebarTypography.rowMinHeight + 11
        case .agent: return SidebarTypography.rowMinHeight + 16
        case .tools: return max(36, SidebarTypography.rowMinHeight + 14)
        case .tasks: return SidebarTypography.rowMinHeight + 6
        case .process, .port: return SidebarTypography.rowMinHeight + 6
        case .text(let text, _):
            let rect = (text as NSString).boundingRect(with: NSSize(width: max(1, table.bounds.width - 12), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)])
            return max(22, ceil(rect.height) + 8)
        }
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let data = rows[row]
        let key = NSUserInterfaceItemIdentifier(data.reuseID)
        let view: NSView
        if let cached = tableView.makeView(withIdentifier: key, owner: self) { view = cached }
        else {
            switch data {
            case .header: view = InfoSectionHeader()
            case .agent: view = SessionInfoAgentView()
            case .tools: view = SidebarToolsView()
            case .tasks: view = InfoTaskPairView()
            case .process: view = InfoInsetView(content: SessionInfoProcessView())
            case .port: view = InfoInsetView(content: SessionInfoPortView())
            case .text: view = InfoInsetView(content: NSTextField(wrappingLabelWithString: ""))
            }
            view.identifier = key
        }
        configure(view, row: data)
        return view
    }
    private func configure(_ view: NSView, row: Row) {
        let inner = (view as? InfoInsetView)?.content ?? view
        switch row {
        case .header(let id, let title, let count): (view as? InfoSectionHeader)?.configure(title: title, count: count, collapsed: collapsed.contains(id)) { [weak self] in self?.toggle(id) }
        case .agent(let data): (view as? SessionInfoAgentView)?.configure(data)
        case .tools(let groups): (view as? SidebarToolsView)?.configure(groups)
        case .tasks(let tasks): (view as? InfoTaskPairView)?.configure(tasks)
        case .process(let process): (inner as? SessionInfoProcessView)?.configure(process)
        case .port(let port): (inner as? SessionInfoPortView)?.configure(port)
        case .text(let text, let warning):
            guard let label = inner as? NSTextField else { return }
            label.stringValue = warning ? "⚠︎ \(text)" : text
            label.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
            label.textColor = warning ? .systemOrange : .secondaryLabelColor
        }
    }
}
final class InfoTableView: NSTableView {
    var onEmptyMouseDown: (NSEvent) -> Void = { _ in }
    override func mouseDown(with event: NSEvent) {
        if row(at: convert(event.locationInWindow, from: nil)) < 0 { onEmptyMouseDown(event) }
        else { super.mouseDown(with: event) }
    }
}
final class InfoTaskPairView: NSView {
    private let first = NativeTaskCardView()
    private let second = NativeTaskCardView()
    override init(frame frameRect: NSRect) { super.init(frame: frameRect); addSubview(first); addSubview(second) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ tasks: [NativeTaskItem]) {
        if let task = tasks.first { first.configure(task) }
        second.isHidden = tasks.count < 2
        if tasks.count > 1 { second.configure(tasks[1]) }
    }
    override func layout() {
        super.layout()
        let width = max(0, floor((bounds.width - 18) / 2))
        first.frame = NSRect(x: 12, y: 3, width: width, height: max(0, bounds.height - 6))
        second.frame = NSRect(x: first.frame.maxX + 6, y: 3, width: width, height: max(0, bounds.height - 6))
    }
}
private final class InfoInsetView: NSView {
    let content: NSView
    init(content: NSView) { self.content = content; super.init(frame: .zero); addSubview(content) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() { super.layout(); content.frame = NSRect(x: 12, y: 0, width: max(0, bounds.width - 12), height: bounds.height) }
}
final class InfoSectionHeader: NSView {
    private let button = InfoTrackedButton()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        button.alignment = .left
        button.imagePosition = .imageLeading
        addSubview(button)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(title: String, count: Int, collapsed: Bool, action: @escaping () -> Void) {
        button.title = count > 0 ? "\(title)  \(count)" : title
        button.image = NSImage(systemSymbolName: collapsed ? "chevron.right" : "chevron.down", accessibilityDescription: nil)
        button.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .semibold)
        button.setAccessibilityLabel(title)
        button.setAccessibilityValue(L10n.t(collapsed ? "Collapsed" : "Expanded"))
        button.onInvoke = action
    }
    override func layout() { super.layout(); button.frame = NSRect(x: 8, y: 3, width: max(0, bounds.width - 16), height: max(0, bounds.height - 11)) }
}
