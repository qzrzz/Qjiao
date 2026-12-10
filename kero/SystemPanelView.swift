import AppKit
import Combine

/// 表格仅复用可见站点；指标与输入控件长期保留，采样不重建侧栏视图树。
final class SystemPanelView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row: Equatable { case cpu, memory, disk, gap(Int), network, localIP, publicIP, proxy, header, site(UUID) }
    private let scroll = SystemPanelScrollView()
    let table = SystemMetricsTableView()
    private let cpu = SystemMetricRowView()
    private let memory = SystemMetricRowView()
    private let disk = SystemMetricRowView()
    private let network = SystemNetworkRowView()
    private let localIP = SystemAddressRowView()
    private let publicIP = SystemAddressRowView()
    private let proxy = SystemProxyRowView()
    private let header = SystemReachabilityHeaderView()
    private let dragBackground: NSView
    private var rows: [Row] = []
    private var data = SystemPanelData()
    private var sitesByID: [UUID: SystemReachabilityItem] = [:]
    private var actions = SystemPanelActions()
    private var subscriptions = Set<AnyCancellable>()
    private var lastWidth: CGFloat = -1
    private var lastRowHeight: CGFloat = -1
    private var editor: SystemSiteEditor?
    override var isFlipped: Bool { true }
    init(dragBackground: NSView = NSView()) {
        self.dragBackground = dragBackground
        super.init(frame: .zero)
        addSubview(dragBackground)
        let column = NSTableColumn(identifier: .init("system"))
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.focusRingType = .none
        table.dragEmpty = { [weak self] event in self?.dragBackground.mouseDown(with: event) }
        scroll.dragEmpty = { [weak self] event in self?.dragBackground.mouseDown(with: event) }
        scroll.documentView = table
        scroll.drawsBackground = false
        // 与原 SystemPanel 及 Project/Info 面板一致不显示滚动条指示器，避免遮挡右侧折线图；滚轮/触控板仍可正常滚动。
        scroll.hasVerticalScroller = false
        addSubview(scroll)
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        for publisher in [Theme.changes.objectWillChange.eraseToAnyPublisher(), AppSettings.shared.objectWillChange.eraseToAnyPublisher(), L10n.shared.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in Task { @MainActor [weak self] in self?.apply(force: true) } }.store(in: &subscriptions)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ data: SystemPanelData, actions: SystemPanelActions) {
        let changed = self.data != data
        if self.data.snapshot.reachability != data.snapshot.reachability {
            sitesByID = Dictionary(data.snapshot.reachability.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        }
        self.data = data
        self.actions = actions
        // 回调可改变，即使快照不变也需要更新控件持有的动作。
        apply(force: changed)
    }
    private func apply(force: Bool) {
        let cpuFraction = (data.snapshot.cpuUsagePercent ?? 0) / 100
        cpu.configure(title: L10n.t("CPU"), percent: data.snapshot.cpuUsagePercent.map { String(format: "%.0f%%", $0) }, detail: nil, tooltip: nil, history: data.cpuHistory.map { $0 / 100 }, capacity: data.historyCapacity, fraction: cpuFraction, hasValue: data.snapshot.cpuUsagePercent != nil, tint: data.loadColor(cpuFraction, hasValue: data.snapshot.cpuUsagePercent != nil), showsRefresh: true, busy: data.isRefreshing)
        cpu.onRefresh = actions.refresh
        memory.configure(title: L10n.t("Mem"), percent: data.memoryPercentText, detail: data.memoryDetailText, tooltip: data.memoryTooltip, history: data.memoryHistory, capacity: data.historyCapacity, fraction: data.memoryFraction, hasValue: data.snapshot.memoryUsedBytes != nil, tint: data.loadColor(data.memoryFraction, hasValue: data.snapshot.memoryUsedBytes != nil))
        let hasDisk = data.snapshot.diskTotalBytes != nil || data.snapshot.diskWriteBytesSession != nil
        disk.configure(title: L10n.t("Disk"), percent: data.diskPercentText, detail: data.diskDetailText, tooltip: data.diskCapacityTooltip, history: data.diskHistory.map(data.writeRateNormalize(data.diskHistory)), capacity: data.diskHistoryCapacity, fraction: data.diskUsedFraction, hasValue: hasDisk, tint: data.loadColor(data.diskUsedFraction, hasValue: hasDisk))
        network.configure(data)
        localIP.configure(data: data, publicOnly: false, combined: true, copy: actions.copyText)
        let splitIP = data.snapshot.publicIPv4Address != nil && localIP.minimumCombinedWidth > scroll.contentSize.width
        if splitIP { localIP.configure(data: data, publicOnly: false, combined: false, copy: actions.copyText) }
        publicIP.configure(data: data, publicOnly: true, combined: false, copy: actions.copyText)
        localIP.onRefresh = actions.refreshIP
        publicIP.onRefresh = actions.refreshIP
        proxy.configure(data, copy: actions.copyText)
        header.configure(data, actions: actions)
        header.onAdd = { [weak self] in self?.editSite(nil) }
        var next: [Row] = [.cpu, .memory, .disk, .gap(0), .network, .localIP]
        if splitIP { next.append(.publicIP) }
        next += [.proxy, .gap(1), .header]
        if data.interval != .off { next += data.snapshot.reachability.map { .site($0.id) } }
        let heightChanged = lastRowHeight != SystemPanelTypography.rowHeight
        lastRowHeight = SystemPanelTypography.rowHeight
        if rows != next || heightChanged {
            rows = next
            table.reloadData()
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
        } else {
            // 更新可见行，保留选择文本和滚动位置；不重新创建每个站点。
            for row in rows.indices {
                if case .site(let id) = rows[row], let view = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? SystemSiteRowView {
                    configureSite(view, id: id)
                }
            }
        }
        if force { needsDisplay = true }
    }
    private func configureSite(_ view: SystemSiteRowView, id: UUID) {
        guard let item = sitesByID[id] else { return }
        view.configure(item, data: data, actions: actions) { [weak self] item in self?.editSite(item) }
    }
    private func editSite(_ site: SystemReachabilityItem?) {
        guard editor == nil, let window else { return }
        let actions = actions
        let next = SystemSiteEditor(site: site) { name, url, method in
            if let site { actions.updateSite(site.id, name, url, method) }
            else { actions.addSite(name, url, method) }
        }
        editor = next
        next.present(on: window) { [weak self, weak next] in
            guard let self, self.editor === next else { return }
            self.editor = nil
        }
    }
    func stop() { editor?.cancel(); editor = nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
    }
    override func layout() {
        super.layout()
        dragBackground.frame = bounds
        let frame = bounds.insetBy(dx: 10, dy: 8)
        if scroll.frame != frame { scroll.frame = frame }
        viewportChanged()
    }
    @objc private func viewportChanged() {
        let width = scroll.contentSize.width
        guard width != lastWidth else { return }
        lastWidth = width
        table.tableColumns.first?.width = max(0, width)
        apply(force: false)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .gap = rows[row] { return 8 }
        return SystemPanelTypography.rowHeight
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .cpu: return cpu
        case .memory: return memory
        case .disk: return disk
        case .network: return network
        case .localIP: return localIP
        case .publicIP: return publicIP
        case .proxy: return proxy
        case .header: return header
        case .gap: return NSView()
        case .site(let id):
            let key = NSUserInterfaceItemIdentifier("site")
            let view = tableView.makeView(withIdentifier: key, owner: self) as? SystemSiteRowView ?? SystemSiteRowView()
            view.identifier = key
            configureSite(view, id: id)
            return view
        }
    }
}

/// 指标下面的空白继续承担窗口拖动，不让表格吞掉鼠标事件。
final class SystemMetricsTableView: NSTableView {
    var dragEmpty: (NSEvent) -> Void = { _ in }
    override func mouseDown(with event: NSEvent) {
        if row(at: convert(event.locationInWindow, from: nil)) < 0 { dragEmpty(event) }
        else { super.mouseDown(with: event) }
    }
}

private final class SystemPanelScrollView: NSScrollView {
    var dragEmpty: (NSEvent) -> Void = { _ in }
    override func mouseDown(with event: NSEvent) { dragEmpty(event) }
}
