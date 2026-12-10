import AppKit
import Combine

/// 主窗口的布局与挂载由 AppKit 持有。侧栏由调用方提供临时宿主。
final class NativeMainWorkspaceView: NSView {
    private let manager: TerminalManager
    private let preferences: UserDefaults
    private let makeLeftSidebar: () -> NSView
    private var leftSidebar: NSView?
    private let header: NSView
    private let rightSidebar: NSView
    private let workspace = PaneWorkspaceView()
    private let parking = TerminalParkingContainerView()
    private let switcher = NativeTabSwitcherView()
    private let material = NSVisualEffectView()
    private let backgroundTint = NSView()
    private let empty = NativeWorkspaceEmptyView()
    private let splitDrag: TabSplitDragController
    private var palette: CommandPalettePanelView?
    private var subscriptions = Set<AnyCancellable>()
    private var membershipSubscriptions = Set<AnyCancellable>()
    private var updateScheduled = false
    private var rebuildMembership = true
    private var mounted = false
    private var leftWidth: CGFloat = 220
    private var rightWidth: CGFloat = 240
    private let leftGrip = NativeSidebarWidthGrip()
    private let rightGrip = NativeSidebarWidthGrip()
    private var activeWidthDrag: NativeSidebarWidthGrip?
    private var lastLayout: LayoutState?
    private var lastTab: PaneTab?
    private var lastDiffIDs: Set<UUID> = []
    private var parkedIDs: [UUID] = []
    private var usesMaterial = false

    private struct LayoutState: Equatable {
        let left, right: CGFloat
        let header: CGFloat
        let size: NSSize
    }

    override var isFlipped: Bool { true }

    init(manager: TerminalManager, preferences: UserDefaults = .standard, splitDrag: TabSplitDragController,
         header: NSView, rightSidebar: NSView, makeLeftSidebar: @escaping () -> NSView) {
        self.manager = manager
        self.preferences = preferences
        self.splitDrag = splitDrag
        self.header = header
        self.rightSidebar = rightSidebar
        self.makeLeftSidebar = makeLeftSidebar
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        backgroundTint.wantsLayer = true
        workspace.makeSurface = { content, _, _, _ in
            switch content {
            case .session(let session): return TerminalPaneView(session: session)
            case .browser(let browser): return BrowserPaneView(browser: browser)
            case .file(let file): return FilePaneSurface(file: file, makeImageBuildSheet: NativeImageBuildView.makeViewerSheet)
            case .diff(let diff): return DiffPaneView(diff: diff)
            }
        }
        workspace.actions = PaneContentActions(
            onSplit: { [weak manager] in manager?.split(toward: $0) },
            onNewBrowserTab: { [weak manager] in manager?.newBrowserTab(initialURL: $0) },
            onNewBrowserPane: { [weak manager] in manager?.newBrowserPane(initialURL: $0) },
            onNewFileTab: { [weak manager] in manager?.openFile($0) },
            onNewFilePane: { [weak manager] in manager?.openFileToSide($0) }
        )
        workspace.onClosePane = { [weak manager] in manager?.closePane($0) }
        empty.onCreate = { [weak manager] hasProject in
            if hasProject { manager?.newSession() } else { manager?.newProject() }
        }
        empty.onOpenDirectory = { [weak manager] in _ = manager?.addProject(at: $0) }
        switcher.configure(manager: manager)
        [material, backgroundTint, parking, workspace, empty, header, rightSidebar, leftGrip, rightGrip, switcher].forEach { addSubview($0) }
        configureGrips()
        readWidths()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, !mounted {
            mounted = true
            subscribe()
            manager.reloadActiveProjectTheme()
            AgentWatcher.shared.activate(manager: manager)
            reconcile()
        } else if window == nil, mounted {
            stop()
        }
    }

    private func subscribe() {
        manager.$projects.dropFirst().sink { [weak self] _ in self?.queueUpdate(membership: true) }.store(in: &subscriptions)
        for changes in [manager.$selectedProjectID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                        manager.$isLeftSidebarVisible.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                        manager.$isPanelVisible.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                        manager.$isCommandPaletteVisible.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                        AppSettings.shared.$tabsLayoutMode.dropFirst().map { _ in () }.eraseToAnyPublisher()] {
            changes.sink { [weak self] in self?.queueUpdate() }.store(in: &subscriptions)
        }
        for changes in [AppSettings.shared.objectWillChange.eraseToAnyPublisher(),
                        Theme.changes.objectWillChange.eraseToAnyPublisher(),
                        L10n.shared.objectWillChange.eraseToAnyPublisher()] {
            changes.sink { [weak self] in
                Task { @MainActor [weak self] in self?.refreshAppearance() }
            }.store(in: &subscriptions)
        }
        let notifications = NotificationCenter.default
        if let window {
            notifications.publisher(for: NSWindow.didResignKeyNotification, object: window)
                .sink { [weak self] _ in
                    Task { @MainActor [weak self] in self?.cancelWidthDrag() }
                }.store(in: &subscriptions)
        }
        notifications.publisher(for: UserDefaults.didChangeNotification, object: preferences)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.readWidths() } }.store(in: &subscriptions)
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            notifications.publisher(for: name).sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshMaterialState() }
            }.store(in: &subscriptions)
        }
    }

    private func subscribeToMembership() {
        membershipSubscriptions.removeAll()
        for project in manager.projects {
            project.$tabs.dropFirst().sink { [weak self] _ in self?.queueUpdate(membership: true) }.store(in: &membershipSubscriptions)
            project.$selectedTabID.dropFirst().sink { [weak self] _ in self?.queueUpdate() }.store(in: &membershipSubscriptions)
            project.$chromeSelectedTabID.dropFirst().sink { [weak self] _ in self?.queueUpdate() }.store(in: &membershipSubscriptions)
            for tab in project.tabs {
                tab.$layout.dropFirst().sink { [weak self] _ in self?.queueUpdate(membership: true) }.store(in: &membershipSubscriptions)
                tab.$isZoomed.dropFirst().sink { [weak self] _ in self?.queueUpdate() }.store(in: &membershipSubscriptions)
                for session in tab.sessions {
                    session.$isInitialized.dropFirst().sink { [weak self] _ in self?.queueUpdate() }.store(in: &membershipSubscriptions)
                }
            }
        }
    }

    private func queueUpdate(membership: Bool = false) {
        rebuildMembership = rebuildMembership || membership
        guard mounted, !updateScheduled else { return }
        updateScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            updateScheduled = false
            if mounted { reconcile() }
        }
    }

    private var activeTab: PaneTab? {
        guard let project = manager.selectedProject else { return nil }
        return project.selectedTab ?? project.tabs.first { $0.id == project.chromeSelectedTabID } ?? project.tabs.first
    }

    private func reconcile() {
        if rebuildMembership {
            rebuildMembership = false
            subscribeToMembership()
        }
        if manager.isLeftSidebarVisible, leftSidebar == nil {
            let view = makeLeftSidebar()
            leftSidebar = view
            addSubview(view, positioned: .below, relativeTo: leftGrip)
        } else if !manager.isLeftSidebarVisible {
            leftSidebar?.removeFromSuperview()
            leftSidebar = nil
        }
        rightSidebar.isHidden = !manager.isPanelVisible
        leftGrip.isHidden = leftSidebar == nil
        rightGrip.isHidden = rightSidebar.isHidden
        switcher.configure(manager: manager)

        let tab = activeTab
        let openDiffs = manager.openDiffIDs
        if lastTab !== tab || lastDiffIDs != openDiffs || needsWorkspaceConfiguration {
            lastTab = tab
            lastDiffIDs = openDiffs
            needsWorkspaceConfiguration = false
            workspace.configure(tab: tab, splitDrag: splitDrag, openDiffIDs: openDiffs)
        }
        let visible = Set(tab?.sessions.map(\.id) ?? [])
        let parked = manager.projects.flatMap(\.sessions).filter { $0.isInitialized && !visible.contains($0.id) }
        if parked.map(\.id) != parkedIDs {
            parkedIDs = parked.map(\.id)
            parking.mount(parked)
        }
        empty.isHidden = tab != nil
        refreshAppearance()
        updatePalette()
        needsLayout = true
    }

    private var needsWorkspaceConfiguration = true

    private func updatePalette() {
        if manager.isCommandPaletteVisible, palette == nil {
            let model = CommandPaletteCommands.makeModel(manager: manager, showSettings: QjiaoApplicationDelegate.openSettings)
            let view = CommandPalettePanelView(model: model)
            view.onDismiss = { [weak manager] in manager?.dismissCommandPalette() }
            view.updateAppearance(needsMaterial: usesMaterial)
            view.frame = bounds
            addSubview(view, positioned: .below, relativeTo: switcher)
            palette = view
        } else if !manager.isCommandPaletteVisible, let view = palette {
            view.stop()
            view.removeFromSuperview()
            palette = nil
            manager.restoreFocusAfterCommandPalette()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard mounted else { return }
        manager.refreshAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        guard mounted else { return }
        let settings = AppSettings.shared
        let materialNeeded = settings.windowBackgroundOpacity < 1 || settings.visualEffectAlpha < 1
        if materialNeeded != usesMaterial {
            usesMaterial = materialNeeded
            palette?.updateAppearance(needsMaterial: materialNeeded)
        }
        material.isHidden = !materialNeeded
        material.material = settings.resolvedVisualEffectMaterial
        material.blendingMode = settings.resolvedVisualEffectBlendingMode
        material.alphaValue = CGFloat(settings.visualEffectAlpha)
        refreshMaterialState()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backgroundTint.layer?.backgroundColor = Theme.background.withAlphaComponent(settings.windowBackgroundOpacity).cgColor
            workspace.layer?.backgroundColor = lastTab.map { $0.diffs.isEmpty ? Theme.background.cgColor : NSColor.clear.cgColor }
            leftGrip.lineColor = Theme.divider
            rightGrip.lineColor = Theme.divider
        }
        if !empty.isHidden { empty.configure(hasProject: manager.selectedProject != nil) }
    }

    private func refreshMaterialState() {
        let settings = AppSettings.shared
        material.state = settings.resolvedVisualEffectState ??
            (settings.visualEffectState == "followsApp" ? (NSApp.isActive ? .active : .inactive) : .followsWindowActiveState)
    }

    override func layout() {
        super.layout()
        let targetLeft = leftSidebar == nil ? 0 : leftWidth
        let targetRight = rightSidebar.isHidden ? 0 : rightWidth + 1
        // 窗口很窄时只缩小当前窗口的可见宽度，保留存储的侧栏偏好。
        let sideBudget = max(0, bounds.width - min(120, bounds.width))
        let scale = targetLeft + targetRight > 0 ? min(1, sideBudget / (targetLeft + targetRight)) : 1
        let left = floor(targetLeft * scale)
        let right = floor(targetRight * scale)
        let centerWidth = max(0, bounds.width - left - right)
        let top = MainHeaderLayout(width: centerWidth, mode: AppSettings.shared.tabsLayoutMode,
                                   tabCount: manager.selectedProject?.tabs.count ?? 0, hasProject: manager.selectedProject != nil,
                                   showsLeftToggle: leftSidebar == nil, isPaneZoomed: manager.isPaneZoomed)
        let headerHeight = min(bounds.height, top.height)
        let next = LayoutState(left: left, right: right, header: headerHeight, size: bounds.size)
        guard lastLayout != next else { return }
        lastLayout = next
        let center = NSRect(x: left, y: 0, width: centerWidth, height: bounds.height)
        material.frame = center
        backgroundTint.frame = center
        leftSidebar?.frame = NSRect(x: 0, y: 0, width: left, height: bounds.height)
        rightSidebar.frame = NSRect(x: bounds.width - right, y: 0, width: right, height: bounds.height)
        header.frame = NSRect(x: left, y: 0, width: centerWidth, height: headerHeight)
        let body = NSRect(x: left, y: headerHeight, width: centerWidth, height: max(0, bounds.height - headerHeight))
        workspace.frame = body
        // 跨区域拖动以顶栏左上角为原点。
        workspace.globalOrigin = NSPoint(x: body.minX - header.frame.minX, y: body.minY - header.frame.minY)
        empty.frame = body
        parking.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
        leftGrip.frame = NSRect(x: left - 6, y: 0, width: 13, height: bounds.height)
        rightGrip.frame = NSRect(x: bounds.width - right - 6, y: 0, width: 13, height: bounds.height)
        palette?.frame = bounds
        switcher.frame = bounds
    }

    private func configureGrips() {
        leftGrip.setAccessibilityLabel(L10n.t("Resize left sidebar"))
        rightGrip.setAccessibilityLabel(L10n.t("Resize right sidebar"))
        for grip in [leftGrip, rightGrip] {
            grip.onBegin = { [weak self, weak grip] in
                guard let self, let grip else { return 0 }
                activeWidthDrag = grip
                return grip === leftGrip ? leftWidth : rightWidth
            }
            grip.onMove = { [weak self, weak grip] width in
                if let self, let grip { updateWidth(width, grip: grip) }
            }
            grip.onEnd = { [weak self, weak grip] in
                guard let self, let grip else { return }
                activeWidthDrag = nil
                let isLeft = grip === leftGrip
                preferences.set(Double(isLeft ? leftWidth : rightWidth), forKey: isLeft ? "leftSidebarWidth" : "rightSidebarWidth")
            }
            grip.onReset = { [weak self, weak grip] in
                guard let self, let grip else { return }
                updateWidth(grip === leftGrip ? 220 : 240, grip: grip)
                grip.onEnd()
            }
        }
        rightGrip.direction = -1
    }

    private func readWidths() {
        guard activeWidthDrag == nil else { return }
        let left = preferences.object(forKey: "leftSidebarWidth") as? Double ?? 220
        let right = preferences.object(forKey: "rightSidebarWidth") as? Double ?? 240
        let clampedLeft = min(400, max(160, left))
        let clampedRight = min(500, max(180, right))
        guard leftWidth != clampedLeft || rightWidth != clampedRight else { return }
        leftWidth = clampedLeft
        rightWidth = clampedRight
        needsLayout = true
    }

    private func updateWidth(_ width: CGFloat, grip: NativeSidebarWidthGrip) {
        if grip === leftGrip { leftWidth = min(400, max(160, width)) }
        else { rightWidth = min(500, max(180, width)) }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func cancelWidthDrag() {
        guard let grip = activeWidthDrag else { return }
        grip.cancelDrag()
        activeWidthDrag = nil
        readWidths()
    }

    private func stop() {
        cancelWidthDrag()
        mounted = false
        rebuildMembership = true
        needsWorkspaceConfiguration = true
        subscriptions.removeAll()
        membershipSubscriptions.removeAll()
        palette?.stop()
        palette?.removeFromSuperview()
        palette = nil
        workspace.detach()
        lastTab = nil
        lastDiffIDs = []
        parking.unmountAll()
        parkedIDs = []
        switcher.detach()
    }
}

final class NativeSidebarWidthGrip: NSView {
    var direction: CGFloat = 1
    var lineColor = NSColor.separatorColor { didSet { if lineColor != oldValue { needsDisplay = true } } }
    var onBegin: () -> CGFloat = { 0 }
    var onMove: (CGFloat) -> Void = { _ in }
    var onEnd: () -> Void = {}
    var onReset: () -> Void = {}
    private var start: (pointer: CGFloat, width: CGFloat)?
    private var moved = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        lineColor.setFill()
        NSRect(x: floor(bounds.midX), y: 0, width: 1, height: bounds.height).fill()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .columnResize) }

    func cancelDrag() { start = nil }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onReset(); return }
        moved = false
        start = (event.locationInWindow.x, onBegin())
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let delta = event.locationInWindow.x - start.pointer
        guard moved || abs(delta) >= 1 else { return }
        moved = true
        NSCursor.columnResize.set()
        onMove(start.width + direction * delta)
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        mouseDragged(with: event)
        start = nil
        onEnd()
    }
}
