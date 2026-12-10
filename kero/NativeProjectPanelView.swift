import AppKit
import Combine

/// 右侧 Project 面板：纯 AppKit 管理项目头区、工具入口、Package 清单、Launchers、项目任务与进程/端口。
final class NativeProjectPanelView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row {
        case tools([SidebarToolGroup])
        case header(HeaderConfig)
        case packageInfo(SidebarProbe.PackageInfo, String)
        case launcher(ProjectLaunchCommand, expanded: Bool)
        case launcherEmpty
        case task(NativeTaskItem)
        case process(SessionInfoProcessItem)
        case port(SessionInfoPortItem)
        case text(String, Bool)

        var identity: String {
            switch self {
            case .tools: return "tools"
            case .header(let cfg): return "header:" + cfg.id
            case .packageInfo(_, let root): return "package:" + root
            case .launcher(let cmd, let exp): return "launcher:\(cmd.id.uuidString):\(exp):\(cmd.type.rawValue)"
            case .launcherEmpty: return "launcher-empty"
            case .task(let item): return "task:" + item.data.id
            case .process(let item): return "process:\(item.data.pid)"
            case .port(let item): return "port:\(item.data.id)"
            case .text(let msg, let warn): return "text:\(warn):" + msg
            }
        }

        var reuseID: String {
            switch self {
            case .tools: return "tools"
            case .header: return "header"
            case .packageInfo: return "package"
            case .launcher: return "launcher"
            case .launcherEmpty: return "launcher-empty"
            case .task: return "task"
            case .process: return "process"
            case .port: return "port"
            case .text: return "text"
            }
        }
    }

    private struct HeaderConfig {
        struct Action {
            let symbol: String
            let help: String
            let enabled: Bool
            let perform: () -> Void
        }
        let id: String
        let title: String
        let count: Int
        let actions: [Action]
        let makeMoreMenu: (() -> NSMenu)?
    }

    let header = NativeProjectHeaderView()
    let table = InfoTableView()
    private let scroll = NSScrollView()
    private let dragBackground: NSView

    private let model: ProjectPanelModel
    private let manager: TerminalManager
    private weak var project: Project?

    private var rows: [Row] = []
    private var collapsed = Set<String>()
    private var lastCounts: [String: Int] = [:]
    private var expandedLauncherID: UUID?
    private var draggedLauncherID: UUID?
    private var lastWidth: CGFloat = -1
    private var lastRowHeight: CGFloat = -1
    private var textRows = IndexSet()

    private var subscriptions = Set<AnyCancellable>()
    private var projectSubscriptions = Set<AnyCancellable>()
    private var refreshScheduled = false

    override var isFlipped: Bool { true }

    init(model: ProjectPanelModel, project: Project?, manager: TerminalManager, dragBackground: NSView = WindowDragNSView()) {
        self.model = model
        self.project = project
        self.manager = manager
        self.dragBackground = dragBackground
        super.init(frame: .zero)

        addSubview(dragBackground)
        addSubview(header)

        table.addTableColumn(NSTableColumn(identifier: .init("project")))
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
        scroll.hasVerticalScroller = false
        addSubview(scroll)

        header.onRefresh = { [weak model] in model?.refresh() }
        header.onOpenTerminal = { [weak self] dir in self?.project?.newSession(directory: dir) }

        setContext(project: project)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setContext(project next: Project?) {
        let changed = self.project !== next
        self.project = next
        if changed {
            expandedLauncherID = nil
            draggedLauncherID = nil
            lastCounts.removeAll()
            collapsed.removeAll()
            subscribeProject()
        }
        refresh()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        subscriptions.removeAll()
        projectSubscriptions.removeAll()
        guard window != nil else { return }
        for publisher in [
            model.objectWillChange.eraseToAnyPublisher(),
            manager.objectWillChange.eraseToAnyPublisher(),
            CodeEditorRegistry.shared.objectWillChange.eraseToAnyPublisher(),
            AIToolRegistry.shared.objectWillChange.eraseToAnyPublisher(),
            Theme.changes.objectWillChange.eraseToAnyPublisher(),
            AppSettings.shared.objectWillChange.eraseToAnyPublisher(),
            L10n.shared.objectWillChange.eraseToAnyPublisher()
        ] {
            publisher.sink { [weak self] in self?.scheduleRefresh() }.store(in: &subscriptions)
        }
        subscribeProject()
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        scheduleRefresh()
    }

    private func subscribeProject() {
        projectSubscriptions.removeAll()
        guard window != nil, let project else { return }
        project.objectWillChange.sink { [weak self] in self?.scheduleRefresh() }.store(in: &projectSubscriptions)
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            refreshScheduled = false
            refresh()
        }
    }

    func refresh() {
        let root = model.rootPath
        header.configure(
            project: project,
            rootPath: root,
            shellCount: model.sessionShellCount,
            isRefreshing: model.isRefreshing
        )
        rebuild()
        needsLayout = true
    }

    private func rebuild() {
        let root = model.rootPath
        let prefersLight = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let projectID = project?.id
        let isCurrent = { [weak self] () -> Bool in
            guard let self else { return false }
            return manager.selectedProjectID == projectID && model.rootPath == root
        }

        var next: [Row] = []
        let tools = buildTools(path: root, prefersLight: prefersLight, isCurrent: isCurrent)
        if !tools.isEmpty { next.append(.tools(tools)) }

        func applySection(
            id: String,
            title: String,
            count: Int,
            actions: [HeaderConfig.Action] = [],
            makeMoreMenu: (() -> NSMenu)? = nil,
            initialCollapsedWhenEmpty: Bool = false,
            body: [Row]
        ) {
            if let old = lastCounts[id], old != count {
                if count == 0 { collapsed.insert(id) }
                else if old == 0 { collapsed.remove(id) }
            } else if lastCounts[id] == nil && count == 0 && initialCollapsedWhenEmpty {
                collapsed.insert(id)
            }
            lastCounts[id] = count
            next.append(.header(.init(id: id, title: title, count: count, actions: actions, makeMoreMenu: makeMoreMenu)))
            if !collapsed.contains(id) { next += body }
        }

        if let packageInfo = model.packageInfo {
            let moreMenu: () -> NSMenu = { [weak self] in
                guard let self else { return NSMenu() }
                return NativeProjectPackageView.makeHeaderMoreMenu(
                    info: packageInfo,
                    rootPath: root,
                    manager: manager
                ) { [weak self] in
                    guard let self, !root.isEmpty else { return }
                    manager.openFile((root as NSString).appendingPathComponent(packageInfo.manifest.fileName))
                }
            }
            applySection(id: "package", title: L10n.t("PACKAGE"), count: 0, makeMoreMenu: moreMenu, body: [.packageInfo(packageInfo, root)])
        }

        if let project {
            let launcherActions = [
                HeaderConfig.Action(symbol: "play.fill", help: L10n.t("Run all launchers in order"), enabled: !project.launchCommands.isEmpty) { [weak manager] in
                    manager?.runAllLaunchCommands()
                },
                HeaderConfig.Action(symbol: "plus", help: L10n.t("Add Launcher"), enabled: true) { [weak self, weak project] in
                    guard let self, let project else { return }
                    collapsed.remove("launchers")
                    let command = ProjectLaunchCommand()
                    project.addLaunchCommand(command)
                    expandedLauncherID = command.id
                    rebuild()
                }
            ]
            let launcherRows: [Row] = project.launchCommands.isEmpty
                ? [.launcherEmpty]
                : project.launchCommands.map { .launcher($0, expanded: expandedLauncherID == $0.id) }
            applySection(
                id: "launchers",
                title: L10n.t("LAUNCHERS"),
                count: project.launchCommands.count,
                actions: launcherActions,
                initialCollapsedWhenEmpty: true,
                body: launcherRows
            )

            let taskSections = TasksPanelContent.sections(
                model: model,
                project: project,
                manager: manager,
                runPackage: { [weak manager] name, mode in
                    manager?.runPackageScript(name, mode: mode, directory: root)
                },
                editPackage: { [weak manager] in
                    guard !root.isEmpty else { return }
                    manager?.openFile((root as NSString).appendingPathComponent("package.json"))
                }
            )
            let activeIDs = Set(taskSections.map(\.id))
            for id in ["npm", "gradle", "just", "cargo", "cmake", "makefile"] where !activeIDs.contains(id) {
                lastCounts[id] = 0
                collapsed.insert(id)
            }
            for section in taskSections {
                var taskRows: [Row] = []
                if let warning = section.warning { taskRows.append(.text(warning, true)) }
                if section.tasks.isEmpty { taskRows.append(.text(section.emptyText, false)) }
                // Project 面板与原版一致使用单列脚本行（底部 Tasks 面板保留双列卡片）。
                taskRows += section.tasks.map { .task($0) }
                applySection(
                    id: section.id,
                    title: section.title,
                    count: section.tasks.count,
                    initialCollapsedWhenEmpty: true,
                    body: taskRows
                )
            }
        }

        let copy: (String) -> Void = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        let processRows: [Row] = model.processes.isEmpty
            ? [.text(L10n.t("No running processes"), false)]
            : model.processes.map { process in
                .process(SessionInfoProcessItem(data: process, kill: { [weak model] force in
                    guard isCurrent() else { return }
                    model?.kill(process.pid, force: force)
                }, copy: copy))
            }
        applySection(id: "processes", title: L10n.t("PROCESSES"), count: model.processes.count, initialCollapsedWhenEmpty: true, body: processRows)

        let portRows: [Row] = model.ports.isEmpty
            ? [.text(L10n.t("No listening ports"), false)]
            : model.ports.map { port in
                .port(SessionInfoPortItem(data: port, kill: { [weak model] force in
                    guard isCurrent() else { return }
                    model?.kill(port.pid, force: force)
                }, copy: copy, open: {
                    if let url = port.url { NSWorkspace.shared.open(url) }
                }))
            }
        applySection(id: "ports", title: L10n.t("PORTS"), count: model.ports.count, initialCollapsedWhenEmpty: true, body: portRows)

        let structureChanged = rows.map(\.identity) != next.map(\.identity)
        rows = next
        textRows = IndexSet(rows.indices.filter { if case .text = rows[$0] { return true }; return false })
        let heightChanged = lastRowHeight != SidebarTypography.rowMinHeight
        lastRowHeight = SidebarTypography.rowMinHeight

        if structureChanged {
            table.reloadData()
        } else {
            table.enumerateAvailableRowViews { [self] _, index in
                guard rows.indices.contains(index),
                      let view = table.view(atColumn: 0, row: index, makeIfNecessary: false) else { return }
                configure(view, row: rows[index])
            }
        }
        if structureChanged || heightChanged {
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
        }
    }

    private func buildTools(path: String, prefersLight: Bool, isCurrent: @escaping () -> Bool) -> [SidebarToolGroup] {
        var groups: [SidebarToolGroup] = []
        let editors = CodeEditorRegistry.shared
        if let preferred = editors.preferredEditor {
            let choices = editors.installedEditors.map { editor in
                let source = TerminalAppIconCatalog.shared.source(forProcessNames: [editor.displayName.lowercased(), editor.bundleId.lowercased()])
                let img = toolIcon(image: editor.iconImage(size: 16, prefersLight: prefersLight), source: source, fallback: editor.symbolName)
                return SidebarToolChoice(id: editor.id, name: editor.displayName, icon: img, selected: editor.id == preferred.id) {
                    guard isCurrent() else { return }
                    if editors.preferredBundleId != editor.bundleId { editors.preferredBundleId = editor.bundleId }
                    if !path.isEmpty { editors.open(path: path, with: editor) }
                }
            }
            groups.append(.init(id: "editor", title: L10n.t("Choose code editor"), choices: choices, enabled: !path.isEmpty))
        }
        let ai = AIToolRegistry.shared
        if let preferred = ai.preferredTool {
            let choices = ai.installedTools.map { tool in
                let source = TerminalAppIconCatalog.shared.source(forProcessName: tool.cliCommand ?? tool.displayName.lowercased())
                    ?? tool.bundleId.flatMap { TerminalAppIconCatalog.shared.source(forProcessName: $0) }
                let img = toolIcon(image: tool.iconImage(size: 16, prefersLight: prefersLight), source: source, fallback: tool.symbolName)
                return SidebarToolChoice(
                    id: tool.id,
                    name: tool.displayName,
                    icon: img,
                    selected: tool.id == preferred.id,
                    section: tool.kind == .cli ? L10n.t("CLI") : nil
                ) { [weak manager] in
                    guard isCurrent() else { return }
                    if ai.preferredToolId != tool.id { ai.preferredToolId = tool.id }
                    if !path.isEmpty { ai.open(path: path, with: tool, terminalManager: manager) }
                }
            }
            groups.append(.init(id: "ai", title: L10n.t("Choose AI tool"), choices: choices, enabled: !path.isEmpty))
        }
        return groups
    }

    private func toolIcon(image: NSImage?, source: TerminalAppIconSource?, fallback: String) -> NSImage? {
        guard let image else { return NSImage(systemSymbolName: fallback, accessibilityDescription: nil) }
        guard let source, TerminalAppIconCatalog.shared.isTemplate(source) else { return image }
        let copy = (image.copy() as? NSImage) ?? image
        copy.isTemplate = true
        return copy
    }

    private func toggleSection(_ id: String) {
        if collapsed.contains(id) { collapsed.remove(id) }
        else { collapsed.insert(id) }
        rebuild()
    }

    // MARK: - Layout

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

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

    override func mouseDown(with event: NSEvent) { dragBackground.mouseDown(with: event) }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .tools: return max(36, SidebarTypography.rowMinHeight + 14)
        case .header: return SidebarTypography.rowMinHeight + 11
        case .packageInfo(let info, _): return NativeProjectPackageView.preferredHeight(for: info)
        case .launcher(let cmd, let expanded): return NativeLauncherRowView.rowHeight(for: cmd, expanded: expanded)
        case .launcherEmpty: return SidebarTypography.rowMinHeight + 4
        case .task: return SidebarTypography.rowMinHeight + 4
        case .process, .port: return SidebarTypography.rowMinHeight + 6
        case .text(let text, _):
            let rect = (text as NSString).boundingRect(
                with: NSSize(width: max(1, table.bounds.width - 16), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)]
            )
            return max(22, ceil(rect.height) + 8)
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let data = rows[row]
        let key = NSUserInterfaceItemIdentifier(data.reuseID)
        let view: NSView
        if let cached = tableView.makeView(withIdentifier: key, owner: self) {
            view = cached
        } else {
            switch data {
            case .tools: view = SidebarToolsView()
            case .header: view = ProjectSectionHeaderView()
            case .packageInfo: view = NativeProjectPackageView()
            case .launcher: view = NativeLauncherRowView()
            case .launcherEmpty: view = LauncherEmptyRowView()
            case .task: view = ProjectInsetView(content: NativeTaskCardView(style: .row))
            case .process: view = ProjectInsetView(content: SessionInfoProcessView())
            case .port: view = ProjectInsetView(content: SessionInfoPortView())
            case .text: view = ProjectInsetView(content: NSTextField(wrappingLabelWithString: ""))
            }
            view.identifier = key
        }
        configure(view, row: data)
        return view
    }

    private func configure(_ view: NSView, row: Row) {
        let inner = (view as? ProjectInsetView)?.content ?? view
        switch row {
        case .tools(let groups):
            (view as? SidebarToolsView)?.configure(groups)
        case .header(let cfg):
            (view as? ProjectSectionHeaderView)?.configure(
                title: cfg.title,
                count: cfg.count,
                collapsed: collapsed.contains(cfg.id),
                actions: cfg.actions.map { ($0.symbol, $0.help, $0.enabled, $0.perform) },
                makeMoreMenu: cfg.makeMoreMenu
            ) { [weak self] in self?.toggleSection(cfg.id) }
        case .packageInfo(let info, let root):
            (view as? NativeProjectPackageView)?.configure(info: info, rootPath: root) { [weak model] in
                model?.refresh()
            }
        case .launcher(let command, let expanded):
            guard let rowView = view as? NativeLauncherRowView else { return }
            rowView.onRun = { [weak manager] cmd in manager?.runLaunchCommand(cmd) }
            rowView.onToggleExpanded = { [weak self] id in
                guard let self else { return }
                expandedLauncherID = expandedLauncherID == id ? nil : id
                rebuild()
            }
            rowView.onUpdate = { [weak project] updated in
                project?.updateLaunchCommand(updated)
            }
            rowView.onDelete = { [weak self, weak project] id in
                guard let self, let project, let idx = project.launchCommands.firstIndex(where: { $0.id == id }) else { return }
                if expandedLauncherID == id { expandedLauncherID = nil }
                project.removeLaunchCommands(at: IndexSet(integer: idx))
                rebuild()
            }
            rowView.onDragMove = { [weak self] sourceID, windowPoint in
                self?.handleLauncherDrag(sourceID: sourceID, windowPoint: windowPoint)
            }
            rowView.onDragEnd = { [weak self] in
                self?.draggedLauncherID = nil
                self?.rebuild()
            }
            rowView.configure(
                command: command,
                projectDirectory: model.rootPath,
                expanded: expanded,
                dragged: draggedLauncherID == command.id
            )
        case .launcherEmpty:
            (view as? LauncherEmptyRowView)?.configure { [weak self, weak project] in
                guard let self, let project else { return }
                collapsed.remove("launchers")
                let cmd = ProjectLaunchCommand()
                project.addLaunchCommand(cmd)
                expandedLauncherID = cmd.id
                rebuild()
            }
        case .task(let item):
            (inner as? NativeTaskCardView)?.configure(item)
        case .process(let item):
            (inner as? SessionInfoProcessView)?.configure(item)
        case .port(let item):
            (inner as? SessionInfoPortView)?.configure(item)
        case .text(let text, let warning):
            guard let label = inner as? NSTextField else { return }
            label.stringValue = warning ? "⚠︎ \(text)" : text
            label.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
            label.textColor = warning ? .systemOrange : .secondaryLabelColor
        }
    }

    private func handleLauncherDrag(sourceID: UUID, windowPoint: NSPoint) {
        draggedLauncherID = sourceID
        let tablePoint = table.convert(windowPoint, from: nil)
        let targetRow = table.row(at: tablePoint)
        guard rows.indices.contains(targetRow), case .launcher(let targetCmd, _) = rows[targetRow],
              targetCmd.id != sourceID else { return }
        project?.moveLaunchCommand(id: sourceID, before: targetCmd.id)
    }
}

private final class ProjectInsetView: NSView {
    let content: NSView
    init(content: NSView) { self.content = content; super.init(frame: .zero); addSubview(content) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        // 单列行留出右侧 6pt 对称边距（table 本身在 x = 6），与工具栏及分隔区齐平。
        content.frame = NSRect(x: 10, y: 1, width: max(0, bounds.width - 14), height: max(0, bounds.height - 2))
    }
}

private final class ProjectSectionHeaderView: NSView {
    private let toggleButton = InfoTrackedButton()
    private let moreButton = NativeSidebarButton()
    private var actionButtons: [NativeSidebarButton] = []
    private var makeMoreMenu: (() -> NSMenu)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        toggleButton.alignment = .left
        toggleButton.imagePosition = .imageLeading
        moreButton.onInvoke = { [weak self] in
            guard let self, let menu = makeMoreMenu?() else { return }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 2), in: moreButton)
        }
        addSubview(toggleButton)
        addSubview(moreButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        title: String,
        count: Int,
        collapsed: Bool,
        actions: [(symbol: String, help: String, enabled: Bool, perform: () -> Void)],
        makeMoreMenu: (() -> NSMenu)?,
        onToggle: @escaping () -> Void
    ) {
        toggleButton.title = count > 0 ? "\(title)  \(count)" : title
        toggleButton.image = NSImage(systemSymbolName: collapsed ? "chevron.right" : "chevron.down", accessibilityDescription: nil)
        toggleButton.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .semibold)
        toggleButton.setAccessibilityLabel(title)
        toggleButton.setAccessibilityValue(L10n.t(collapsed ? "Collapsed" : "Expanded"))
        toggleButton.onInvoke = onToggle

        self.makeMoreMenu = makeMoreMenu
        moreButton.isHidden = makeMoreMenu == nil
        moreButton.configure("ellipsis", label: L10n.t("More Package Options"))

        while actionButtons.count > actions.count { actionButtons.removeLast().removeFromSuperview() }
        while actionButtons.count < actions.count {
            let btn = NativeSidebarButton()
            actionButtons.append(btn)
            addSubview(btn)
        }
        for (btn, spec) in zip(actionButtons, actions) {
            btn.configure(spec.symbol, label: spec.help)
            btn.isEnabled = spec.enabled
            btn.onInvoke = spec.perform
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        var right = max(8, bounds.width - 8)
        let btnY = floor((bounds.height - 18) / 2) + 2
        for btn in actionButtons.reversed() {
            right -= 18
            btn.frame = NSRect(x: right, y: btnY, width: 18, height: 18)
            right -= 4
        }
        if !moreButton.isHidden {
            right -= 18
            moreButton.frame = NSRect(x: right, y: btnY, width: 18, height: 18)
            right -= 4
        }
        toggleButton.frame = NSRect(x: 8, y: 5, width: max(0, right - 8), height: max(0, bounds.height - 11))
    }
}

private final class LauncherEmptyRowView: NSView {
    private let label = NSTextField(labelWithString: "")
    private let addButton = NSButton(title: "", target: nil, action: nil)
    private var onAdd: () -> Void = {}

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.textColor = .tertiaryLabelColor
        addButton.isBordered = false
        addButton.target = self
        addButton.action = #selector(addClicked)
        addSubview(label)
        addSubview(addButton)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(onAdd: @escaping () -> Void) {
        self.onAdd = onAdd
        let font = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
        label.stringValue = L10n.t("No launchers")
        label.font = font
        addButton.title = L10n.t("Add Launcher")
        addButton.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .medium)
        addButton.contentTintColor = Theme.cursor
        needsLayout = true
    }

    @objc private func addClicked() { onAdd() }

    override func layout() {
        super.layout()
        let left: CGFloat = 20
        let right = bounds.width - 8
        let addW = addButton.intrinsicContentSize.width + 6
        addButton.frame = NSRect(x: max(left, right - addW), y: 2, width: addW, height: max(0, bounds.height - 4))
        label.frame = NSRect(x: left, y: 3, width: max(0, addButton.frame.minX - left - 6), height: max(0, bounds.height - 6))
    }
}
