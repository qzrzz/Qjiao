import AppKit
import Combine

/// 左侧项目列表只挂载滚动视口中的行。拖拽期间保留原始响应者。
final class NativeProjectSidebar: NSView, NSSearchFieldDelegate {
    private static let groupGlassHorizontalMargin: CGFloat = 4
    private let manager: TerminalManager
    private let groups = ProjectGroupStore.shared
    private let backdrop = NSVisualEffectView()
    private let tint = NSView()
    private let headerDrag = WindowDragNSView()
    private let footerDrag = WindowDragNSView()
    private let scroll = NSScrollView()
    private let document = ProjectSidebarDocument()
    private let selectionGlass = NSGlassEffectView()
    private let groupScroll = ProjectGroupScrollView()
    private let groupDocument = ProjectSidebarDocument()
    private let groupIndicator = NSView()
    private let search = NSSearchField()
    private let empty = NSTextField(wrappingLabelWithString: "")
    private let pin = NativeSidebarButton()
    private let collapse = NativeSidebarButton()
    private let add = NativeSidebarButton()
    private let more = NativeSidebarButton()
    private let theme = NativeSidebarButton()
    private let settings = NativeSidebarButton()
    private let addGroup = NativeSidebarButton()
    private let groupLine = NSView()
    private let footerLine = NSView()
    private let dropOutline = CAShapeLayer()
    private var groupButtons: [String: NativeIconTitleButton] = [:]
    private var subscriptions = Set<AnyCancellable>()
    private var projectSubscriptions = Set<AnyCancellable>()
    private var trackedProjects: [UUID: ObjectIdentifier] = [:]
    private var visibleProjects: [Project] = []
    private var frames: [NSRect] = []
    private var rows: [UUID: NativeProjectSidebarRow] = [:]
    private var unused: [NativeProjectSidebarRow] = []
    private var indexes: [UUID: Int] = [:]
    private var pendingSelection: UUID?
    private var dragID: UUID?
    private var dropGroup: String?
    private var schedulePending = false
    private var timer: Timer?
    private var lastGroup: String?
    private var lastSearchQuery = ""
    private var isSearching: Bool { !lastSearchQuery.isEmpty }
    private var revealSelectedGroup = true
    private var taskErrors: [(title: String, id: UUID, message: String, current: (UUID) -> String?, clear: (UUID) -> Void)] = []
    private var draggingFolder = false
    private var lastProjectOrder: [UUID] = []
    private var lastRowWidth: CGFloat = -1
    private var rowsNeedLayout = true
    var openIconPicker: (Project, NSWindow) -> Void = { _, _ in }

    override var isFlipped: Bool { true }

    init(manager: TerminalManager) {
        self.manager = manager
        super.init(frame: .zero)
        wantsLayer = true
        tint.wantsLayer = true
        dropOutline.fillColor = nil
        dropOutline.lineWidth = 2
        dropOutline.isHidden = true
        layer?.addSublayer(dropOutline)
        registerForDraggedTypes([.fileURL])
        selectionGlass.cornerRadius = 8
        if #available(macOS 27, *) { selectionGlass.effectIsInteractive = true }
        selectionGlass.isHidden = true
        groupIndicator.wantsLayer = true
        groupIndicator.layer?.cornerRadius = 6
        groupIndicator.isHidden = true
        document.addSubview(selectionGlass)
        document.addSubview(empty)
        groupDocument.addSubview(groupIndicator)
        for (surface, content) in [(scroll, document), (groupScroll, groupDocument)] {
            surface.documentView = content
            surface.drawsBackground = false
            content.onBlankMouseDown = { [weak self] event in self?.headerDrag.mouseDown(with: event) }
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        empty.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        empty.textColor = .tertiaryLabelColor
        search.controlSize = .large
        search.focusRingType = .none
        search.sendsSearchStringImmediately = true
        search.delegate = self
        groupLine.wantsLayer = true
        footerLine.wantsLayer = true
        [backdrop, tint, headerDrag, footerDrag, scroll, search, groupLine, groupScroll, footerLine,
         pin, collapse, add, more, theme, settings, addGroup].forEach { addSubview($0) }
        wireButtons()
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func wireButtons() {
        pin.onInvoke = { [weak self] in
            guard let self, let window else { return }
            window.isAlwaysOnTop.toggle()
            NotificationCenter.default.post(name: .windowAlwaysOnTopDidChange, object: window)
            refreshAppearance()
        }
        collapse.onInvoke = { [weak manager] in manager?.toggleLeftSidebar() }
        add.onInvoke = { [weak manager] in manager?.newProject() }
        settings.onInvoke = QjiaoApplicationDelegate.openSettings
        addGroup.onInvoke = { [weak self] in self?.createGroup() }
        more.onInvoke = { [weak self] in
            guard let self else { return }
            menus().more().popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.height), in: more)
        }
        theme.onInvoke = { [weak self] in
            guard let self else { return }
            let settings = AppSettings.shared
            switch settings.theme {
            case .system: settings.theme = isDark ? .light : .dark
            case .light: settings.theme = .dark
            case .dark: settings.theme = .light
            }
        }
        theme.onMenu = { [weak self] in self?.menus().appearance() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        subscriptions.removeAll()
        timer?.invalidate()
        timer = nil
        if let window {
            for changes in [manager.$projects.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                            manager.$chromeSelectedProjectID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                            manager.$selectedProjectID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                            AppSettings.shared.$sidebarFontSize.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                            groups.objectWillChange.eraseToAnyPublisher(),
                            L10n.shared.objectWillChange.eraseToAnyPublisher()] {
                changes.sink { [weak self] in self?.schedule() }.store(in: &subscriptions)
            }
            for publisher in [Theme.changes.objectWillChange.eraseToAnyPublisher(),
                              AppSettings.shared.objectWillChange.eraseToAnyPublisher()] {
                publisher.sink { [weak self] in
                    Task { @MainActor [weak self] in self?.refreshAppearance() }
                }.store(in: &subscriptions)
            }
            let center = NotificationCenter.default
            center.publisher(for: .windowAlwaysOnTopDidChange, object: window)
                .sink { [weak self] _ in self?.refreshAppearance() }.store(in: &subscriptions)
            center.publisher(for: NSWindow.didResignKeyNotification, object: window)
                .sink { [weak self] _ in self?.finishDrag(commit: false) }.store(in: &subscriptions)
            center.publisher(for: NSWindow.didEndSheetNotification, object: window)
                .sink { [weak self] _ in
                    Task { @MainActor [weak self] in self?.showNextTaskError() }
                }.store(in: &subscriptions)
            observeTaskErrors()
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
                center.publisher(for: name).sink { [weak self] _ in self?.updateBackdropState() }.store(in: &subscriptions)
            }
            let update = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                assumeMainActor {
                    guard let self else { return }
                    for row in self.rows.values { row.refreshStatus(manager: self.manager) }
                }
            }
            RunLoop.main.add(update, forMode: .common)
            timer = update
            reconcile()
        } else {
            finishDrag(commit: false)
            taskErrors.removeAll()
            projectSubscriptions.removeAll()
            trackedProjects.removeAll()
            for id in Array(rows.keys) { recycle(id) }
        }
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
        refreshVisible()
    }

    private func refreshAppearance() {
        let settings = AppSettings.shared
        backdrop.material = settings.resolvedVisualEffectMaterial
        backdrop.blendingMode = settings.resolvedVisualEffectBlendingMode
        backdrop.alphaValue = settings.visualEffectAlpha
        updateBackdropState()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let alpha = Theme.isDefault(dark: isDark) ? 0.5 : 0.7
            tint.layer?.backgroundColor = Theme.sidebar.withAlphaComponent(alpha).cgColor
            let glassTint = (isDark ? NSColor.black : .white).withAlphaComponent(0.06)
            selectionGlass.tintColor = glassTint
            groupIndicator.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.09).cgColor
            groupLine.layer?.backgroundColor = Theme.divider.withAlphaComponent(0.6).cgColor
            footerLine.layer?.backgroundColor = Theme.divider.cgColor
            dropOutline.strokeColor = Theme.cursor.cgColor
        }
        let pinned = window?.isAlwaysOnTop == true
        pin.configure(pinned ? "pin.fill" : "pin", label: L10n.t(pinned ? "Stop Keeping on Top" : "Keep Window on Top"), active: pinned)
        collapse.configure("sidebar.left", label: L10n.t("Toggle Left Sidebar (⌘B)"), active: true)
        add.configure("plus", label: L10n.t("New Project (⌘N)"))
        more.configure("ellipsis", label: L10n.t("More Options"))
        theme.configure(isDark ? "moon.fill" : "sun.max.fill", label: L10n.format("Theme: %@", settings.theme.title))
        self.settings.configure("gearshape", label: L10n.t("Settings (⌘,)"))
        addGroup.configure("plus", label: L10n.t("New Group"))
    }

    private func updateBackdropState() {
        let settings = AppSettings.shared
        backdrop.state = settings.resolvedVisualEffectState ??
            (settings.visualEffectState == "followsApp" ? (NSApp.isActive ? .active : .inactive) : .followsWindowActiveState)
    }

    private func schedule() {
        guard !schedulePending else { return }
        schedulePending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            schedulePending = false
            if window != nil { reconcile() }
        }
    }

    private func subscribeToProjects() {
        let identities = Dictionary(uniqueKeysWithValues: manager.projects.map { ($0.id, ObjectIdentifier($0)) })
        guard identities != trackedProjects else { return }
        for id in Array(rows.keys) where identities[id] != trackedProjects[id] { recycle(id) }
        trackedProjects = identities
        projectSubscriptions.removeAll()
        for project in manager.projects {
            let publishers = [project.$isArchived, project.$useAutoTitle].map { $0.dropFirst().map { _ in () }.eraseToAnyPublisher() }
            let textPublishers = [project.$groupID, project.$customName, project.$description]
                .map { $0.dropFirst().map { _ in () }.eraseToAnyPublisher() }
            let appearance = project.$icon.dropFirst().map { _ in () }.eraseToAnyPublisher()
            let tabs = project.$tabs.dropFirst().map { _ in () }.eraseToAnyPublisher()
            for publisher in publishers + textPublishers + [tabs, appearance] {
                publisher.sink { [weak self] in self?.schedule() }.store(in: &projectSubscriptions)
            }
        }
    }

    private func reconcile() {
        subscribeToProjects()
        if lastGroup != groups.selectedID {
            lastGroup = groups.selectedID
            revealSelectedGroup = true
            clearSearch(resignFocus: true)
            scroll.contentView.scroll(to: .zero)
        }
        search.isHidden = false
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if query != lastSearchQuery {
            lastSearchQuery = query
            scroll.contentView.scroll(to: .zero)
        }
        if query.isEmpty {
            visibleProjects = manager.visibleProjects
        } else {
            // 全局跨分组搜索所有项目（含已归档），优先展示未归档项目再展示已归档项目。
            let matches = manager.projects.filter {
                $0.name.localizedCaseInsensitiveContains(query) ||
                    ($0.description?.localizedCaseInsensitiveContains(query) ?? false) ||
                    $0.projectDirectory.localizedCaseInsensitiveContains(query)
            }
            visibleProjects = matches.filter { !$0.isArchived } + matches.filter(\.isArchived)
        }
        let keys = visibleProjects.map(\.id)
        if keys != lastProjectOrder {
            lastProjectOrder = keys
            indexes = Dictionary(uniqueKeysWithValues: visibleProjects.enumerated().map { ($0.element.id, $0.offset) })
        }
        empty.isHidden = !visibleProjects.isEmpty
        let emptyKey = query.isEmpty
            ? (groups.selectedID == ProjectGroup.archivedID ? "No archived projects" :
                groups.selectedID == ProjectGroup.currentID ? "No open projects" : "No projects in this group")
            : "No matching projects"
        empty.stringValue = L10n.t(emptyKey)
        search.placeholderString = L10n.t("Search projects...")
        search.setAccessibilityLabel(L10n.t("Search projects"))
        rowsNeedLayout = true
        refreshAppearance()
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func controlTextDidChange(_ obj: Notification) { reconcile() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === search, !textView.hasMarkedText() else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if !search.stringValue.isEmpty {
                clearSearch(resignFocus: false)
                reconcile()
            } else {
                window?.makeFirstResponder(nil)
            }
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)), isSearching {
            if let first = visibleProjects.first {
                activateSearchResult(first)
            }
            return true
        }
        return false
    }

    private func clearSearch(resignFocus: Bool) {
        if resignFocus, (search.currentEditor() != nil || window?.firstResponder === search) {
            window?.makeFirstResponder(nil)
        }
        search.abortEditing()
        search.stringValue = ""
        lastSearchQuery = ""
    }

    private func searchBadge(for project: Project) -> (text: String, isArchived: Bool) {
        if project.isArchived {
            return (L10n.t("Archived"), true)
        }
        let groupID = project.groupID ?? ProjectGroup.personalID
        let name = groups.group(id: groupID)?.displayName ?? ProjectGroup.defaultPersonal().displayName
        return (name, false)
    }

    private func activateSearchResult(_ project: Project) {
        clearSearch(resignFocus: true)
        if project.isArchived {
            manager.unarchiveProject(project)
        } else {
            manager.revealProjectInSidebar(project)
        }
        lastGroup = groups.selectedID
        revealSelectedGroup = true
        reconcile()
    }

    private func observeTaskErrors() {
        let icon = LocalAIIconTaskStore.shared
        icon.$states.dropFirst().sink { [weak self, weak icon] states in
            guard let self, let icon else { return }
            for (id, state) in states where rows[id] != nil && !state.isRunning {
                guard let message = state.lastError, !message.isEmpty, message != icon.states[id]?.lastError else { continue }
                taskErrors.append(("AI Select Icon", id, message, { icon.states[$0]?.lastError }, icon.clearError))
            }
            scheduleTaskError()
        }.store(in: &subscriptions)
        let meta = LocalAIProjectMetaTaskStore.shared
        meta.$states.dropFirst().sink { [weak self, weak meta] states in
            guard let self, let meta else { return }
            for (id, state) in states where rows[id] != nil && !state.isRunning {
                guard let message = state.lastError, !message.isEmpty, message != meta.states[id]?.lastError else { continue }
                taskErrors.append(("AI Name & Desc & Icon", id, message, { meta.states[$0]?.lastError }, meta.clearError))
            }
            scheduleTaskError()
        }.store(in: &subscriptions)
    }

    private func scheduleTaskError() {
        guard !taskErrors.isEmpty else { return }
        Task { @MainActor [weak self] in self?.showNextTaskError() }
    }

    private func showNextTaskError() {
        guard let window, window.attachedSheet == nil else { return }
        while !taskErrors.isEmpty {
            let error = taskErrors.removeFirst()
            guard error.current(error.id) == error.message else { continue }
            menus().showError(error.title, message: error.message) {
                if error.current(error.id) == error.message { error.clear(error.id) }
            }
            return
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let resized = frame.size != newSize
        super.setFrameSize(newSize)
        if resized { needsLayout = true }
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        tint.frame = bounds
        headerDrag.frame = bounds
        let h = bounds.height
        let w = bounds.width
        let groupY = max(38, h - 71)
        let footerY = max(0, h - 36)
        footerDrag.frame = NSRect(x: 0, y: footerY, width: w, height: 36)
        let top: CGFloat = 74
        search.frame = NSRect(x: 8, y: 42, width: max(0, w - 16), height: 28)
        scroll.frame = NSRect(x: 0, y: top, width: w, height: max(0, groupY - top))
        if lastRowWidth != scroll.contentSize.width || rowsNeedLayout {
            lastRowWidth = scroll.contentSize.width
            rowsNeedLayout = false
            rebuildRows()
        } else if document.bounds.height < scroll.contentSize.height { rebuildRows() }
        groupLine.frame = NSRect(x: 0, y: groupY, width: w, height: 1)
        footerLine.frame = NSRect(x: 0, y: footerY, width: w, height: 1)
        let groupMargin = Self.groupGlassHorizontalMargin
        let groupViewport = NSRect(x: 8 - groupMargin, y: groupY + 1,
                                   width: max(0, w - 43 + groupMargin), height: max(0, footerY - groupY - 2))
        if groupScroll.frame.width != groupViewport.width { revealSelectedGroup = true }
        groupScroll.frame = groupViewport
        addGroup.frame = NSRect(x: max(0, w - 32), y: groupViewport.midY - 12, width: 24, height: 24)
        collapse.frame = NSRect(x: max(0, w - 36), y: 6, width: 26, height: 26)
        pin.frame = NSRect(x: collapse.frame.minX - 28, y: 6, width: 26, height: 26)
        add.frame = NSRect(x: 8, y: footerY + 6, width: 24, height: 24)
        more.frame = add.frame.offsetBy(dx: 26, dy: 0)
        settings.frame = NSRect(x: max(0, w - 32), y: footerY + 6, width: 24, height: 24)
        theme.frame = settings.frame.offsetBy(dx: -26, dy: 0)
        dropOutline.frame = bounds
        dropOutline.path = CGPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), cornerWidth: 8, cornerHeight: 8, transform: nil)
        layoutGroups()
        refreshVisible()
    }

    private func rebuildRows() {
        let w = max(0, scroll.contentSize.width - 16)
        var y: CGFloat = 8
        frames = visibleProjects.map { project in
            let hasDescription = project.description?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            let doubleLine = rows[project.id]?.showsDescriptionEditor == true || (!project.isArchived && hasDescription)
            let height: CGFloat = doubleLine ? 47 : (project.isArchived ? (isSearching ? 28 : 24) : 36)
            let fontExpansion = max(0, SidebarTypography.bodySize - 13)
            let h = height + fontExpansion * (doubleLine ? 2 : 1)
            defer { y += h + 3 }
            return NSRect(x: 8, y: y, width: w, height: h)
        }
        document.setFrameSize(NSSize(width: scroll.contentSize.width, height: max(scroll.contentSize.height, y + 5)))
        empty.frame = NSRect(x: 16, y: 10, width: max(0, w - 16), height: 40)
    }

    @objc private func viewportChanged() { refreshVisible() }

    private func refreshVisible() {
        guard frames.count == visibleProjects.count else { return }
        let range = scroll.contentView.documentVisibleRect
        var wanted = Set<UUID>()
        if !range.isEmpty, !frames.isEmpty {
            var lo = 0, hi = frames.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if frames[mid].maxY > range.minY { hi = mid } else { lo = mid + 1 }
            }
            while lo < frames.count, frames[lo].minY < range.maxY {
                wanted.insert(visibleProjects[lo].id)
                lo += 1
            }
        }
        if let dragID { wanted.insert(dragID) }
        for id in Array(rows.keys) where !wanted.contains(id) && rows[id]?.isEditing != true { recycle(id) }
        let selected = pendingSelection ?? manager.chromeSelectedProjectID ?? manager.selectedProjectID
        for id in wanted {
            guard let index = indexes[id], frames.indices.contains(index) else { continue }
            let project = visibleProjects[index]
            let row: NativeProjectSidebarRow
            if let existing = rows[id] { row = existing }
            else {
                row = unused.popLast() ?? NativeProjectSidebarRow()
                bind(row, project: project)
                document.addSubview(row)
                rows[id] = row
            }
            row.frame = frames[index]
            row.alphaValue = dragID == id ? 0.65 : 1
            let badge = isSearching ? searchBadge(for: project) : nil
            row.configure(project: project, manager: manager, selected: id == selected, index: index,
                          searchBadge: badge?.text, isArchivedBadge: badge?.isArchived ?? false)
        }
        if let selected, wanted.contains(selected), let index = indexes[selected], frames.indices.contains(index) {
            selectionGlass.frame = frames[index]
            selectionGlass.isHidden = false
        } else { selectionGlass.isHidden = true }
    }

    private func recycle(_ id: UUID) {
        guard let row = rows.removeValue(forKey: id) else { return }
        row.reset()
        row.removeFromSuperview()
        if unused.count < 24 { unused.append(row) }
    }

    private func bind(_ row: NativeProjectSidebarRow, project: Project) {
        row.onSelect = { [weak self, weak project] in
            guard let self, let project else { return }
            if isSearching {
                activateSearchResult(project)
                return
            }
            pendingSelection = project.id
            refreshVisible()
            manager.selectProject(id: project.id)
            pendingSelection = nil
        }
        row.onClose = { [weak self, weak project] in if let project { self?.menus().close(project) } }
        row.onUnarchive = { [weak manager, weak project] in if let project { manager?.unarchiveProject(project) } }
        row.onMenu = { [weak self, weak project, weak row] in
            guard let self, let project, let row else { return nil }
            return menus().project(project, row: row)
        }
        row.onDrag = { [weak self, weak project] event in if let project { self?.updateDrag(project.id, event: event) } }
        row.onFinishDrag = { [weak self] in self?.finishDrag(commit: true) }
        row.onEditingChanged = { [weak self] in self?.reconcile() }
    }

    private func layoutGroups() {
        let order = groups.tabs
        let valid = Set(order.map(\.id))
        for id in Array(groupButtons.keys) where !valid.contains(id) { groupButtons.removeValue(forKey: id)?.removeFromSuperview() }
        let index = order.firstIndex { $0.id == groups.selectedID } ?? 0
        let items = order.enumerated().map { position, group in
            SidebarTabLayout.MeasureItem(title: group.displayName, badgeCount: index == position ? manager.projects(inGroupID: group.id).count : 0)
        }
        let layout = SidebarTabLayout.resolve(items: items, activeIndex: index, availableWidth: bounds.width,
                                              trailingReserve: 28, allTitlesExtraSlack: 56)
        let margin = Self.groupGlassHorizontalMargin
        let viewport = groupScroll.contentSize
        let buttonHeight: CGFloat = 24
        let buttonY = (viewport.height - buttonHeight) / 2
        let maxButtonWidth = max(buttonHeight, viewport.width - 2 * margin)
        var x = margin
        for (position, group) in order.enumerated() {
            let button: NativeIconTitleButton
            if let existing = groupButtons[group.id] { button = existing }
            else {
                button = NativeIconTitleButton()
                groupButtons[group.id] = button
                groupDocument.addSubview(button)
            }
            let selected = group.id == groups.selectedID
            let showsTitle = layout.showsTitle(at: position)
            let count = items[position].badgeCount
            let badge = count > 0 ? (count > 99 ? "99+" : String(count)) : ""
            let title = showsTitle ? group.displayName : ""
            button.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.secondarySize, weight: .medium)
            button.configure(group.systemImage, label: group.displayName, active: selected, text: title, badge: badge)
            button.setAccessibilitySelected(selected)
            button.isDropTarget = dropGroup == group.id
            button.onInvoke = { [weak self] in self?.groups.selectedID = group.id }
            button.onMenu = { [weak self] in self?.menus().group(group) }
            let width = max(buttonHeight, min(maxButtonWidth, button.preferredWidth))
            button.frame = NSRect(x: x, y: buttonY, width: width, height: buttonHeight)
            x += width + layout.spacing
        }
        groupDocument.setFrameSize(NSSize(width: max(viewport.width, x - layout.spacing + margin),
                                         height: viewport.height))
        guard let selected = groupButtons[groups.selectedID] else {
            groupIndicator.isHidden = true
            return
        }
        groupIndicator.frame = selected.frame
        groupIndicator.isHidden = false
        if revealSelectedGroup, viewport.width > 0 {
            revealSelectedGroup = false
            groupDocument.scrollToVisible(selected.frame.insetBy(dx: -margin, dy: 0))
        }
    }

    private func createGroup() { menus().renameGroup(groups.addGroup()) }

    private func updateDrag(_ id: UUID, event: NSEvent) {
        dragID = id
        let point = convert(event.locationInWindow, from: nil)
        NSCursor.closedHand.set()
        if groupScroll.frame.contains(point) {
            let local = groupDocument.convert(point, from: self)
            dropGroup = groupButtons.first { $0.value.frame.contains(local) }?.key
        } else {
            dropGroup = nil
            if scroll.frame.contains(point) {
                if !isSearching {
                    let local = document.convert(point, from: self)
                    if let target = frames.firstIndex(where: { $0.contains(local) }), let source = indexes[id], source != target {
                        let row = frames[target]
                        if (target > source && local.y > row.midY + 3) || (target < source && local.y < row.midY - 3) {
                            manager.moveProject(id, to: visibleProjects[target].id)
                            reconcile()
                        }
                    }
                }
                let clip = scroll.contentView
                let movement: CGFloat = point.y < scroll.frame.minY + 14 ? -12 : (point.y > scroll.frame.maxY - 14 ? 12 : 0)
                if movement != 0 {
                    clip.scroll(to: NSPoint(x: 0, y: max(0, min(document.bounds.height - clip.bounds.height, clip.bounds.minY + movement))))
                    scroll.reflectScrolledClipView(clip)
                }
            }
        }
        layoutGroups()
        refreshVisible()
    }

    private func finishDrag(commit: Bool) {
        guard let id = dragID else { return }
        let group = dropGroup
        if !commit { rows[id]?.cancelPress() }
        dragID = nil
        dropGroup = nil
        if commit, let group, let project = manager.projects.first(where: { $0.id == id }) { manager.assign(project, toGroupID: group) }
        NSCursor.arrow.set()
        reconcile()
    }

    private func menus() -> ProjectSidebarMenus {
        ProjectSidebarMenus(manager: manager, groups: groups, window: window, openIconPicker: openIconPicker)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let directories = directories(on: sender.draggingPasteboard)
        setFolderHighlight(!directories.isEmpty)
        return directories.isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { setFolderHighlight(false) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        setFolderHighlight(false)
        let paths = directories(on: sender.draggingPasteboard)
        var accepted = false
        for path in paths { if manager.addProject(at: path) { accepted = true } }
        return accepted
    }

    private func setFolderHighlight(_ value: Bool) {
        guard draggingFolder != value else { return }
        draggingFolder = value
        dropOutline.isHidden = !value
    }

    private func directories(on pasteboard: NSPasteboard) -> [URL] {
        guard !FileTreeModel.isDraggingFromTree,
              FileTreeModel.activeTreeDragPasteboardChangeCount != pasteboard.changeCount,
              pasteboard.availableType(from: [.init("com.qjiao.filetree-item")]) == nil,
              let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return [] }
        return urls.filter { url in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
    }
}

private final class ProjectSidebarDocument: NSView {
    override var isFlipped: Bool { true }
    var onBlankMouseDown: (NSEvent) -> Void = { _ in }
    override func mouseDown(with event: NSEvent) { onBlankMouseDown(event) }
}

private final class ProjectGroupScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        guard let documentView else { return }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        let x = max(0, min(documentView.bounds.width - contentView.bounds.width, contentView.bounds.minX - delta))
        contentView.scroll(to: NSPoint(x: x, y: 0))
        reflectScrolledClipView(contentView)
    }
}
