import AppKit
import Combine

/// 窗口直接管理侧栏 chrome 和原生面板的挂载周期。旧内容仅在对应标签打开时挂载。
final class NativeRightSidebarView: NSView {
    private enum Bottom: String, CaseIterable {
        case system, tasks, note

        var title: String { L10n.t(rawValue.capitalized) }
        var symbol: String {
            switch self {
            case .system: "cpu"
            case .tasks: "play.square"
            case .note: "note.text"
            }
        }
    }

    private enum TopMount: Equatable {
        case project, files, git, info(UUID), empty
    }

    private struct TerminalContext: Equatable {
        let projectObject: ObjectIdentifier?
        let sessionID: UUID?
        let cwd: String?
        let projectDirectory: String?
        let completions: [UUID: UInt64]
    }

    private let manager: TerminalManager
    private let preferences: UserDefaults
    private let chrome = NativeRightSidebarChrome()
    private lazy var fileTree = FileTreeModel()
    private lazy var filesFind = FilesFindModel()
    private lazy var git = GitStatusModel()
    private lazy var projectInfo = ProjectPanelModel()
    private lazy var sessionInfo = SessionInfoModel()
    private lazy var systemInfo = SystemInfoModel()
    private lazy var noteModel = NoteModel()
    private var split = NativeRightSidebarChrome.Split(fraction: 0.70, collapsed: false)
    private var bottom: Bottom = .system
    private var pendingTop: RightPanel?
    private var selectionTask: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()
    private var activeSubscriptions = Set<AnyCancellable>()
    private var refreshTimer: Timer?
    private var gitSyncTick = 0
    private var wasCWDVisible = false
    private var active = false
    private var updateScheduled = false
    private var terminalContext: TerminalContext?
    private var lastPanel: RightPanel?
    private var gitBadge = 0
    private var topMount: TopMount?
    private var bottomMount: Bottom?
    private var infoBinding: SessionInfoPanelBinding?
    private var taskBinding: TasksPanelBinding?
    private var systemBinding: SystemPanelBinding?
    private weak var imageBuildSheet: NSWindow?

    init(manager: TerminalManager, preferences: UserDefaults = .standard) {
        self.manager = manager
        self.preferences = preferences
        super.init(frame: .zero)
        clipsToBounds = true
        chrome.autoresizingMask = [.width, .height]
        addSubview(chrome)
        chrome.onTopTab = { [weak self] id in
            if let panel = RightPanel(rawValue: id) { self?.selectTop(panel) }
        }
        chrome.onBottomTab = { [weak self] id in
            if let panel = Bottom(rawValue: id) { self?.selectBottom(panel) }
        }
        chrome.onToggleBottom = { [weak self] in self?.toggleBottom() }
        chrome.onCommitSplit = { [weak self] in self?.saveSplit($0) }
        readPreferences()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        subscriptions.removeAll()
        guard let window else {
            deactivate()
            if let sheet = imageBuildSheet { sheet.sheetParent?.endSheet(sheet) }
            return
        }
        let center = NotificationCenter.default
        manager.objectWillChange.sink { [weak self] in self?.schedule() }.store(in: &subscriptions)
        for publisher in [Theme.changes.objectWillChange.eraseToAnyPublisher(),
                          AppSettings.shared.objectWillChange.eraseToAnyPublisher(),
                          L10n.shared.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in
                Task { @MainActor [weak self] in self?.refreshAppearance() }
            }.store(in: &subscriptions)
        }
        center.publisher(for: UserDefaults.didChangeNotification, object: preferences)
            .sink { [weak self] _ in self?.schedule() }.store(in: &subscriptions)
        center.publisher(for: NSWindow.didResignKeyNotification, object: window)
            .sink { [weak self] _ in self?.chrome.cancelSplitDrag() }.store(in: &subscriptions)
        reconcile()
    }

    override func viewDidHide() {
        super.viewDidHide()
        deactivate()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        reconcile()
    }

    override func layout() {
        super.layout()
        chrome.frame = bounds
    }

    private func schedule() {
        guard !updateScheduled else { return }
        updateScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            updateScheduled = false
            reconcile()
        }
    }

    private func reconcile() {
        let previousSplit = split
        let previousBottom = bottom
        readPreferences()
        guard window != nil, !isHiddenOrHasHiddenAncestor, manager.isPanelVisible else {
            deactivate()
            return
        }
        if !active {
            activate()
            return
        }

        let context = currentTerminalContext()
        let oldContext = terminalContext
        let panelChanged = lastPanel != manager.panelTab
        let bottomChanged = previousSplit.collapsed != split.collapsed || previousBottom != bottom
        let projectChanged = oldContext?.projectObject != context.projectObject
        let directoryChanged = projectChanged || oldContext?.sessionID != context.sessionID ||
            oldContext?.cwd != context.cwd || oldContext?.projectDirectory != context.projectDirectory
        let completionChanged = oldContext?.completions != context.completions
        terminalContext = context
        guard panelChanged || bottomChanged || directoryChanged || completionChanged || previousSplit != split else { return }
        if panelChanged {
            lastPanel = manager.panelTab
            cancelSelection()
        }
        if projectChanged || (bottomChanged && bottom == .note && !split.collapsed) {
            syncNoteBinding()
        }
        if panelChanged || bottomChanged || directoryChanged || completionChanged {
            syncModels(reloadActivePanel: panelChanged || (bottomChanged && isTasksPanelActive))
        }
        if bottomChanged { syncSystemPolling() }
        updateChrome()
        mountTop()
        if bottomChanged || projectChanged { mountBottom(rebind: projectChanged) }
    }

    private func activate() {
        active = true
        let center = NotificationCenter.default
        git.setAutoRefreshEnabled(true)
        git.setAppActive(NSApp.isActive)
        gitBadge = git.isRepo ? git.totalChangeCount : 0
        git.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.refreshGitBadge() }
        }.store(in: &activeSubscriptions)
        projectInfo.$ports.removeDuplicates().dropFirst().sink { [weak self] ports in
            guard let self else { return }
            manager.updatePackageScriptPorts(with: ports,
                                             shellPids: manager.selectedProject?.sessions.compactMap(\.shellPid) ?? [])
        }.store(in: &activeSubscriptions)
        sessionInfo.$ports.removeDuplicates().dropFirst().sink { [weak self] ports in
            guard let self else { return }
            manager.updatePackageScriptPorts(with: ports, shellPids: [manager.selectedSession?.shellPid].compactMap { $0 })
        }.store(in: &activeSubscriptions)
        center.publisher(for: .qjiaoSidebarPortsDidProbe).sink { [weak self] _ in self?.updateProbedPorts() }
            .store(in: &activeSubscriptions)
        center.publisher(for: .qjiaoSidebarShellDidAttach).sink { [weak self] _ in self?.refreshModels() }
            .store(in: &activeSubscriptions)
        center.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in self?.applicationActive(true) }
            .store(in: &activeSubscriptions)
        center.publisher(for: NSApplication.didResignActiveNotification).sink { [weak self] _ in self?.applicationActive(false) }
            .store(in: &activeSubscriptions)
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            assumeMainActor { self?.refreshTimerTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
        terminalContext = currentTerminalContext()
        lastPanel = manager.panelTab
        syncNoteBinding()
        syncModels(reloadActivePanel: true)
        syncSystemPolling()
        refreshAppearance()
        mountTop()
        mountBottom()
    }

    private func deactivate() {
        guard active else { return }
        active = false
        activeSubscriptions.removeAll()
        refreshTimer?.invalidate()
        refreshTimer = nil
        cancelSelection()
        chrome.cancelSplitDrag()
        git.setAutoRefreshEnabled(false)
        systemInfo.setActive(false)
        projectInfo.setFileMonitoringActive(false)
        sessionInfo.setFileMonitoringActive(false)
        noteModel.flush()
        unmountTop()
        unmountBottom()
        terminalContext = nil
        lastPanel = nil
    }

    private func refreshAppearance() {
        guard active else { return }
        chrome.refreshAppearance()
        updateChrome()
    }

    private func refreshGitBadge() {
        guard active else { return }
        let next = git.isRepo ? git.totalChangeCount : 0
        if next != gitBadge {
            gitBadge = next
            updateChrome()
        }
    }

    private func refreshTimerTick() {
        guard active else { return }
        gitSyncTick += 1
        syncModels(refreshGit: gitSyncTick.isMultiple(of: 5), gitRefreshIfSameRoot: false)
        updateChrome()
    }

    private func refreshModels() {
        guard active else { return }
        syncModels()
        updateChrome()
    }

    private func applicationActive(_ active: Bool) {
        guard self.active else { return }
        if active { syncModels() }
        git.setAppActive(active)
        syncSystemPolling()
        chrome.refreshAppearance()
    }

    private func updateProbedPorts() {
        switch manager.panelTab {
        case .info:
            guard let session = manager.selectedSession else { return }
            manager.updatePackageScriptPorts(with: sessionInfo.ports, shellPids: [session.shellPid].compactMap { $0 })
        default:
            guard shouldSyncProjectInfo else { return }
            manager.updatePackageScriptPorts(with: projectInfo.ports,
                                             shellPids: manager.selectedProject?.sessions.compactMap(\.shellPid) ?? [])
        }
    }

    private func currentTerminalContext() -> TerminalContext {
        let project = manager.selectedProject
        let session = manager.selectedSession
        let completions = Dictionary(uniqueKeysWithValues: (project?.sessions ?? []).map {
            ($0.id, $0.commandCompletionSequence)
        })
        return TerminalContext(projectObject: project.map(ObjectIdentifier.init),
                               sessionID: session?.id, cwd: session?.workingDirectory,
                               projectDirectory: project?.projectDirectory, completions: completions)
    }

    private func mountTop() {
        let target: TopMount
        if manager.panelTab == .info {
            target = manager.selectedProject.map { .info($0.id) } ?? .empty
        } else if manager.panelTab == .git {
            target = .git
        } else if manager.panelTab == .files || manager.panelTab == .cwd {
            target = .files
        } else {
            target = .project
        }
        if target == topMount {
            (chrome.topContent.subviews.first as? NativeGitPanelView)?.setContext(project: manager.selectedProject,
                                                                                session: manager.selectedSession)
            (chrome.topContent.subviews.first as? NativeFileTreePanelView)?.scheduleRefresh()
            (chrome.topContent.subviews.first as? NativeProjectPanelView)?.setContext(project: manager.selectedProject)
            return
        }
        unmountTop()
        topMount = target
        switch target {
        case .project:
            let view = NativeProjectPanelView(model: projectInfo, project: manager.selectedProject, manager: manager)
            chrome.topContent.mount(view)
        case .files:
            let view = NativeFileTreePanelView(manager: manager, model: fileTree, findModel: filesFind, git: git) { [weak self] paths in
                self?.presentImageBuild(paths)
            }
            chrome.topContent.mount(view)
        case .git:
            let view = NativeGitPanelView(model: git, project: manager.selectedProject, session: manager.selectedSession,
                openFile: { [weak manager] path in manager?.openFile(path) },
                openToSide: { [weak manager] path in manager?.openFileToSide(path) },
                openDiff: { [weak manager, weak git] entry, staged in
                    guard let git else { return }
                    manager?.openDiff(repoRoot: git.repoRoot, path: entry.path, staged: staged,
                                      untracked: entry.isUntracked, origPath: entry.origPath)
                }, openCommitDiff: { [weak manager, weak git] commit, file in
                    guard let git else { return }
                    manager?.openCommitDiff(repoRoot: git.repoRoot, path: file.path, commitHash: commit.hash,
                                            parentHash: commit.parentHash, status: file.status, origPath: file.originalPath)
                })
            chrome.topContent.mount(view)
        case .info(let projectID):
            let view = SessionInfoPanelView(dragBackground: WindowDragNSView())
            chrome.topContent.mount(view)
            let binding = SessionInfoPanelBinding()
            binding.bind(.init(model: sessionInfo, manager: manager, projectID: projectID, runPackageScript: { [weak self] name, mode in
                guard let self else { return }
                manager.runPackageScript(name, mode: mode, directory: sessionInfo.cwdPath)
            }, openPackageJSON: { [weak self] in
                guard let self else { return }
                openPackageJSON(in: sessionInfo.cwdPath)
            }), to: view)
            infoBinding = binding
        case .empty:
            break
        }
    }

    private func unmountTop() {
        infoBinding?.stop()
        infoBinding = nil
        for view in chrome.topContent.subviews { view.removeFromSuperview() }
        topMount = nil
    }

    private func mountBottom(rebind: Bool = false) {
        let target = split.collapsed ? nil : bottom
        let changed = target != bottomMount
        if changed {
            unmountBottom()
            bottomMount = target
            switch target {
            case .system:
                let view = SystemPanelView(dragBackground: WindowDragNSView())
                chrome.bottomContent.mount(view)
                let binding = SystemPanelBinding()
                binding.bind(systemInfo, to: view)
                systemBinding = binding
            case .tasks:
                chrome.bottomContent.mount(TasksCollectionView(dragBackground: WindowDragNSView()))
            case .note:
                chrome.bottomContent.mount(NoteEditorView(dragBackground: WindowDragNSView()))
            case nil:
                break
            }
        }
        guard changed || rebind else { return }
        if let view = chrome.bottomContent.subviews.first as? NoteEditorView {
            view.configure(model: noteModel, hasProject: manager.selectedProject != nil)
        }
        if let view = chrome.bottomContent.subviews.first as? TasksCollectionView {
            bindTasks(view)
        }
    }

    private func bindTasks(_ view: TasksCollectionView) {
        guard let project = manager.selectedProject else {
            taskBinding?.stop()
            taskBinding = nil
            view.configure(sections: [], hasProject: false)
            return
        }
        let binding = taskBinding ?? TasksPanelBinding()
        taskBinding = binding
        binding.bind(view: view, panel: .init(model: projectInfo, project: project, manager: manager,
                                              runPackageScript: { [weak self] name, mode in
            guard let self else { return }
            manager.runPackageScript(name, mode: mode, directory: projectInfo.rootPath)
        }, openPackageJSON: { [weak self] in
            guard let self else { return }
            openPackageJSON(in: projectInfo.rootPath)
        }))
    }

    private func unmountBottom() {
        taskBinding?.stop()
        taskBinding = nil
        systemBinding?.stop()
        systemBinding = nil
        for view in chrome.bottomContent.subviews {
            (view as? SystemPanelView)?.stop()
            (view as? NoteEditorView)?.flushAndStop()
            view.removeFromSuperview()
        }
        bottomMount = nil
    }

    private func openPackageJSON(in root: String) {
        guard !root.isEmpty else { return }
        manager.openFile((root as NSString).appendingPathComponent("package.json"))
    }

    private func presentImageBuild(_ paths: [String]) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NativeImageBuildView.makeSheet(session: .fromFileTree(paths: paths))
        imageBuildSheet = sheet
        window.beginSheet(sheet) { [weak self, weak sheet] _ in
            sheet?.orderOut(nil)
            if self?.imageBuildSheet === sheet { self?.imageBuildSheet = nil }
        }
    }

    private func selectTop(_ panel: RightPanel) {
        guard (pendingTop ?? manager.panelTab) != panel else { return }
        cancelSelection()
        let expected = manager.panelTab
        pendingTop = panel
        updateChrome()
        chrome.layoutSubtreeIfNeeded()
        selectionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard let self, active else { return }
            pendingTop = nil
            selectionTask = nil
            if manager.panelTab == expected { manager.panelTab = panel }
            else { updateChrome() }
        }
    }

    private func cancelSelection() {
        selectionTask?.cancel()
        selectionTask = nil
        pendingTop = nil
    }

    private func selectBottom(_ panel: Bottom) {
        if bottom == panel || split.collapsed {
            if bottom != panel {
                preferences.set(panel.rawValue, forKey: "rightSidebarBottomTab")
            }
            toggleBottom()
        } else {
            preferences.set(panel.rawValue, forKey: "rightSidebarBottomTab")
            reconcile()
        }
    }

    private func toggleBottom() {
        var next = split
        next.collapsed.toggle()
        if !next.collapsed && next.fraction >= 0.90 {
            next.fraction = NativeRightSidebarChrome.Split.defaultFraction
        }
        saveSplit(next)
    }

    private func saveSplit(_ value: NativeRightSidebarChrome.Split) {
        preferences.set(value.fraction, forKey: "rightSidebarTopFraction")
        preferences.set(value.collapsed, forKey: "rightSidebarBottomCollapsed")
        reconcile()
    }

    private func readPreferences() {
        let next = preferences.object(forKey: "rightSidebarTopFraction") as? Double
        let fraction = next.flatMap { $0.isFinite ? $0 : nil } ?? NativeRightSidebarChrome.Split.defaultFraction
        split = .init(fraction: fraction, collapsed: preferences.bool(forKey: "rightSidebarBottomCollapsed"))
        bottom = Bottom(rawValue: preferences.string(forKey: "rightSidebarBottomTab") ?? "") ?? .system
    }

    private func updateChrome() {
        var topTabs: [NativeRightSidebarChrome.Tab] = [
            .init(id: RightPanel.project.rawValue, title: L10n.t("Project"), symbol: "shippingbox", help: L10n.t("Project")),
            .init(id: RightPanel.info.rawValue, title: L10n.t("Info"), symbol: "info.circle", help: L10n.t("Info (⇧⌘I)")),
            .init(id: RightPanel.files.rawValue, title: L10n.t("Files"), symbol: "folder", help: L10n.t("Files (⇧⌘E)")),
        ]
        if wasCWDVisible {
            topTabs.append(.init(id: RightPanel.cwd.rawValue, title: L10n.t("CWD"), symbol: "terminal", help: L10n.t("CWD")))
        }
        topTabs.append(.init(id: RightPanel.git.rawValue, title: L10n.t("Git"), symbol: "arrow.triangle.branch",
                            help: L10n.t("Git (⇧⌘G)"), count: gitBadge))
        let selected = pendingTop ?? manager.panelTab
        let bottomTabs = Bottom.allCases.map {
            NativeRightSidebarChrome.Tab(id: $0.rawValue, title: $0.title, symbol: $0.symbol, help: $0.title)
        }
        chrome.configure(top: topTabs, selectedTop: (selected == .start ? .project : selected).rawValue,
                         bottom: bottomTabs, selectedBottom: bottom.rawValue, split: split)
    }

    private func syncNoteBinding() { noteModel.bind(to: manager.selectedProject?.id) }

    private func syncSystemPolling() {
        systemInfo.setActive(active && NSApp.isActive && !split.collapsed && bottom == .system)
    }

    private var isTasksPanelActive: Bool { active && !split.collapsed && bottom == .tasks }

    private var shouldSyncProjectInfo: Bool {
        guard active, manager.selectedProject != nil else { return false }
        return manager.panelTab == .start || manager.panelTab == .project || isTasksPanelActive
    }

    private func syncModels(
        reloadActivePanel: Bool = false,
        refreshGit: Bool = true,
        gitRefreshIfSameRoot: Bool = true
    ) {
        let infoPanelActive = manager.isPanelVisible
            && manager.panelTab == .info
            && manager.selectedSession != nil
        projectInfo.setFileMonitoringActive(shouldSyncProjectInfo)
        sessionInfo.setFileMonitoringActive(infoPanelActive)

        guard let project = manager.selectedProject, active else {
            wasCWDVisible = false
            return
        }
        let session = manager.selectedSession
        let root = projectRoot(for: project, fallback: session)

        // 无论当前 panelTab 是什么，只要侧边栏可见且 refreshGit 为 true（事件驱动
        // 路径：cwd 变化 / 命令完成 / 项目切换 / 应用激活），都更新 git 状态以实时
        // 保持 Git 角标数量精准。定时轮询路径（refreshGit=false）不再驱动 Git——
        // 由 GitStatusModel 内部文件 watcher + 低频兜底心跳负责。
        // 优先使用当前 terminal session 的 cwd，若无 session 或 cwd 为空则回退到项目根目录，确保切换项目时即时同步 Git 状态。
        if refreshGit {
            let gitRoot = project.gitRoot(
                followingSessionAt: session?.currentDirectoryPath ?? "",
                foregroundAt: session?.foregroundDirectoryPath
            )
            if !gitRoot.isEmpty {
                // 只有 Git 子面板需要提交历史、分支和 stash，其余标签只读取角标数据。
                let includeDetails = manager.panelTab == .git
                git.sync(
                    root: gitRoot,
                    refreshIfSameRoot: gitRefreshIfSameRoot,
                    includeDetails: includeDetails
                )
            }
        }

        if shouldSyncProjectInfo {
            // 项目根 + 全 session shell 的进程/端口并集。
            // Project tab 与底部 Tasks tab 共用同一份脚本数据。
            let shellPids = project.sessions.compactMap(\.shellPid)
            projectInfo.sync(
                root: root,
                shellPids: shellPids,
                reloadScripts: reloadActivePanel
            )
        }

        let cwdVisible = session.map { normalizedPath(root) != normalizedPath($0.currentDirectoryPath) } ?? false
        if manager.panelTab == .files, cwdVisible, !wasCWDVisible {
            manager.panelTab = .cwd
        }
        wasCWDVisible = cwdVisible

        if manager.panelTab == .cwd, !cwdVisible {
            manager.panelTab = .files
            return
        }

        switch manager.panelTab {
        case .start, .project:
            break
        case .info:
            // 当前终端 cwd 的 scripts + 本 session 进程/端口。
            guard let session else { return }
            sessionInfo.sync(
                cwd: session.currentDirectoryPath,
                shellName: session.shellName,
                shellPid: session.shellPid,
                reloadScripts: reloadActivePanel
            )
            // Agent 状态：侧栏 Info 可见时激活低频检测。
            AgentWatcher.shared.activate(manager: manager)
            AgentWatcher.shared.refresh(session: session)
        case .files:
            fileTree.sync(root: root)
        case .cwd:
            guard let session else { return }
            fileTree.sync(root: session.currentDirectoryPath)
        case .git:
            break
        }
    }

    private func projectRoot(
        for project: Project,
        fallback session: TerminalSession?
    ) -> String {
        guard let session else {
            return project.projectDirectory
        }
        return project.panelRoot(
            followingSessionAt: session.currentDirectoryPath,
            foregroundAt: session.foregroundDirectoryPath
        ).root
    }

    private func normalizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }
}
