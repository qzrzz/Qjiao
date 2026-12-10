import AppKit
import Combine

/// AppKit owns the tab viewport, the selected glass surface, and the drag transaction.
final class NativeMainHeaderView: NSView {
    private let manager: TerminalManager
    private let splitDrag: TabSplitDragController
    private let dragBackground = WindowDragNSView()
    private let scroll = HeaderTabScrollView()
    private let document = FlippedHeaderView()
    private let glass = NSGlassEffectView()
    private let line = NSView()
    private let left = HeaderActionButton()
    private let right = HeaderActionButton()
    private let new = HeaderActionButton()
    private let list = HeaderActionButton()
    private let zoom = HeaderActionButton()
    private let fade = CAGradientLayer()
    private var subscriptions = Set<AnyCancellable>()
    private var projectSubscriptions = Set<AnyCancellable>()
    private var tabSubscriptions = Set<AnyCancellable>()
    private weak var project: Project?
    private var tabs: [PaneTab] = []
    private var selected: UUID?
    private var pendingSelection: UUID?
    private var frames: [UUID: NSRect] = [:]
    private var slots: [UUID: ElasticTabSlot] = [:]
    private var cells: [UUID: NativeHeaderTabView] = [:]
    private var reuse: [NativeHeaderTabView] = []
    private var widthsNeedRefresh = true
    private var viewportWidth: CGFloat = -1
    private var mode = TabsLayoutMode.elastic
    private var pendingSync = false
    private var pendingTitles = false
    private var icons: Timer?
    private var listPopover: NSPopover?
    private var drag: Drag?
    private var ghost: NSView?
    private var requestedScroll = false
    private var visibleKeys: [UUID] = []
    private var indexByID: [UUID: Int] = [:]
    private var rowStarts: [Int] = []

    private struct Drag {
        let id: UUID
        let grab: NSPoint
        let sourceFrame: NSRect
        let slots: [UUID: ElasticTabSlot]
    }

    override var isFlipped: Bool { true }

    init(manager: TerminalManager, splitDrag: TabSplitDragController) {
        self.manager = manager
        self.splitDrag = splitDrag
        super.init(frame: .zero)
        dragBackground.includeTabsLayoutMenu = true
        line.wantsLayer = true
        glass.cornerRadius = 8
        if #available(macOS 27, *) { glass.effectIsInteractive = true }
        glass.isHidden = true
        document.addSubview(glass)
        scroll.documentView = document
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.mask = fade
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)
        [dragBackground, line, scroll, left, right, new, list, zoom].forEach { addSubview($0) }
        left.onInvoke = { [weak manager] in manager?.toggleLeftSidebar() }
        right.onInvoke = { [weak manager] in manager?.toggleSidebar() }
        new.onInvoke = { [weak self] in self?.project?.newSession() }
        list.onInvoke = { [weak self] in self?.toggleList() }
        zoom.onInvoke = { [weak manager] in manager?.togglePaneZoom() }
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        subscriptions.removeAll()
        icons?.invalidate()
        icons = nil
        if let window {
            for changes in [manager.$selectedProjectID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                            manager.$isLeftSidebarVisible.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                            manager.$isPanelVisible.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                            AppSettings.shared.$tabsLayoutMode.dropFirst().map { _ in () }.eraseToAnyPublisher()] {
                changes.sink { [weak self] _ in self?.queueSync() }.store(in: &subscriptions)
            }
            for changes in [Theme.changes.objectWillChange.eraseToAnyPublisher(), L10n.shared.objectWillChange.eraseToAnyPublisher()] {
                changes.sink { [weak self] _ in
                    Task { @MainActor [weak self] in self?.updateAppearance() }
                }.store(in: &subscriptions)
            }
            NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: window)
                .sink { [weak self] _ in
                    Task { @MainActor [weak self] in self?.endDrag(commit: false) }
                }.store(in: &subscriptions)
            sync()
        } else {
            endDrag(commit: false)
            listPopover?.close()
            projectSubscriptions.removeAll()
            tabSubscriptions.removeAll()
            project = nil
            tabs = []
            recycleAll()
        }
    }

    private func queueSync(titles: Bool = false) {
        pendingTitles = pendingTitles || titles
        guard !pendingSync else { return }
        pendingSync = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pendingSync = false
            if window != nil { sync() }
        }
    }

    private func sync() {
        if project !== manager.selectedProject {
            endDrag(commit: false)
            listPopover?.close()
            project = manager.selectedProject
            pendingSelection = nil
            tabs = []
            recycleAll()
            projectSubscriptions.removeAll()
            tabSubscriptions.removeAll()
            if let project {
                project.$tabs.dropFirst().sink { [weak self] _ in self?.queueSync() }.store(in: &projectSubscriptions)
                project.$selectedTabID.dropFirst().sink { [weak self] id in
                    if self?.pendingSelection == id { self?.pendingSelection = nil }
                    self?.queueSync()
                }.store(in: &projectSubscriptions)
                project.$chromeSelectedTabID.dropFirst().sink { [weak self] id in
                    if self?.pendingSelection != id { self?.pendingSelection = nil }
                    self?.queueSync()
                }.store(in: &projectSubscriptions)
            }
        }
        let next = project?.tabs ?? []
        if next.map(\.id) != tabs.map(\.id) {
            let changedMembership = Set(next.map(\.id)) != Set(tabs.map(\.id))
            tabs = next
            indexByID = Dictionary(uniqueKeysWithValues: tabs.enumerated().map { ($0.element.id, $0.offset) })
            widthsNeedRefresh = true
            if changedMembership { subscribeToTabs() }
            for id in Array(cells.keys) where indexByID[id] == nil { recycle(id) }
            if let drag, indexByID[drag.id] == nil { endDrag(commit: false) }
        }
        let nextSelection = pendingSelection ?? project?.chromeSelectedTabID ?? project?.selectedTabID
        if selected != nextSelection {
            selected = nextSelection
            requestedScroll = true
            widthsNeedRefresh = true
        }
        let newMode = AppSettings.shared.tabsLayoutMode
        if mode != newMode {
            endDrag(commit: false)
            mode = newMode
            scroll.horizontal = mode != .wrap
            requestedScroll = true
            widthsNeedRefresh = true
            scroll.contentView.scroll(to: .zero)
        }
        if pendingTitles {
            pendingTitles = false
            if mode != .wrap { widthsNeedRefresh = true }
        }
        updateAppearance()
        needsLayout = true
    }

    private func subscribeToTabs() {
        tabSubscriptions.removeAll()
        for tab in tabs {
            tab.objectWillChange.sink { [weak self] _ in self?.queueSync(titles: true) }.store(in: &tabSubscriptions)
            if case .session(let session) = tab.focusedContent {
                session.$title.dropFirst().sink { [weak self] _ in self?.queueSync(titles: true) }.store(in: &tabSubscriptions)
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            line.layer?.backgroundColor = Theme.divider.cgColor
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            glass.tintColor = (dark ? NSColor.black : .white).withAlphaComponent(0.06)
        }
        left.configure("sidebar.left", label: L10n.t("Toggle Left Sidebar (⌘B)"), active: false)
        right.configure("sidebar.right", label: L10n.t("Toggle Right Sidebar (⇧⌘B)"), active: manager.isPanelVisible)
        new.configure("plus", label: L10n.t("New Session (⌘T)"), active: false)
        list.configure("chevron.down", label: L10n.t("Show Tab List"), active: listPopover?.isShown == true)
        zoom.configure("arrow.down.forward.and.arrow.up.backward", label: L10n.t("Exit Pane Zoom (⇧⌘↩)"), active: true)
        for (id, cell) in cells {
            if let tab = tab(for: id) { configure(cell, tab: tab) }
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        dragBackground.frame = bounds
        line.frame = NSRect(x: 0, y: max(0, bounds.height - 1), width: bounds.width, height: 1)
        let settings = MainHeaderLayout(width: bounds.width, mode: mode, tabCount: tabs.count, hasProject: project != nil,
                                        showsLeftToggle: !manager.isLeftSidebarVisible, isPaneZoomed: manager.isPaneZoomed)
        let size = HeaderTabActionMetrics.size
        let space = HeaderTabActionMetrics.spacing
        left.isHidden = manager.isLeftSidebarVisible
        left.frame = NSRect(x: settings.leading, y: settings.top, width: size, height: size)
        let x = settings.leading + (left.isHidden ? 0 : size + 12)
        let stripHeight = TabStripMetrics.stripHeight(mode: mode, tabCount: tabs.count, availableWidth: settings.stripWidth)
        if viewportWidth != settings.stripWidth {
            viewportWidth = settings.stripWidth
            widthsNeedRefresh = true
            requestedScroll = true
        }
        if widthsNeedRefresh {
            widthsNeedRefresh = false
            rebuildFrames(available: settings.stripWidth)
        }
        let usedWidth = tabs.isEmpty ? 0 : (mode == .wrap ? settings.stripWidth : min(settings.stripWidth, document.bounds.width))
        scroll.frame = NSRect(x: x, y: settings.top, width: usedWidth, height: stripHeight)
        scroll.isHidden = tabs.isEmpty
        new.isHidden = project == nil
        right.isHidden = project == nil
        list.isHidden = project == nil
        zoom.isHidden = project == nil || !manager.isPaneZoomed
        let toolsX = bounds.width - HeaderTabActionMetrics.edgePadding - size
        if settings.verticalActions {
            new.frame = NSRect(x: toolsX, y: settings.top + (size + space) * 2, width: size, height: size)
            right.frame = NSRect(x: toolsX, y: settings.top, width: size, height: size)
            list.frame = NSRect(x: toolsX, y: settings.top + size + space, width: size, height: size)
            zoom.frame = NSRect(x: toolsX, y: settings.top + (size + space) * 3, width: size, height: size)
        } else {
            new.frame = NSRect(x: x + usedWidth + MainHeaderLayout.newTabSpacing, y: settings.top, width: size, height: size)
            right.frame = NSRect(x: toolsX, y: settings.top, width: size, height: size)
            list.frame = NSRect(x: toolsX - size - space, y: settings.top, width: size, height: size)
            zoom.frame = NSRect(x: toolsX - (size + space) * 2, y: settings.top, width: size, height: size)
        }
        if requestedScroll, drag == nil, !scroll.contentView.bounds.isEmpty {
            requestedScroll = false
            revealSelection()
        }
        updateVisible()
    }

    private func rebuildFrames(available: CGFloat) {
        let spacing = TabStripMetrics.interTabSpacing
        let height = mode == .wrap ? TabStripMetrics.wrapRowHeight : TabStripMetrics.rowHeight
        let titles = tabs.map { $0.displayTitle ?? L10n.t("Untitled Tab") }
        let counts = tabs.map { $0.allPanes.count }
        let widths: [ElasticTabSlot]
        if let drag {
            widths = tabs.map { drag.slots[$0.id] ?? .init(width: TabStripMetrics.relaxedTabMinWidth, iconOnly: false) }
        } else if mode == .elastic {
            widths = TabStripMetrics.resolveElastic(titles: titles, paneCounts: counts,
                                                   activeIndex: selected.flatMap { indexByID[$0] } ?? 0, availableWidth: available)
        } else if mode == .wrap {
            let width = TabStripMetrics.wrapFilledWidth(tabCount: tabs.count, availableWidth: available)
            widths = Array(repeating: .init(width: width, iconOnly: false), count: tabs.count)
        } else {
            let raw = zip(titles, counts).map { TabStripMetrics.idealTitleWidth($0) + TabStripMetrics.accessoryWidth(paneCount: $1) }
            let natural = raw.map { min(TabStripMetrics.relaxedTabMaxWidth, max(TabStripMetrics.relaxedTabMinWidth, $0)) }
            let full = natural.reduce(0, +) + CGFloat(max(0, tabs.count - 1)) * spacing > available
            let measured = full ? raw.map { min(TabStripMetrics.compressedTabMaxWidth, max(TabStripMetrics.compressedTabMinWidth, $0)) } : natural
            widths = measured.map { .init(width: $0, iconOnly: false) }
        }
        var x: CGFloat = 0
        var y: CGFloat = 0
        rowStarts = tabs.isEmpty ? [] : [0]
        let widthList = widths.map(\.width)
        if mode == .wrap { rowStarts = TabStripMetrics.packWrapRows(widths: widthList, availableWidth: available).compactMap(\.first) }
        var row = 0
        frames.removeAll(keepingCapacity: true)
        slots.removeAll(keepingCapacity: true)
        for (index, tab) in tabs.enumerated() {
            if row + 1 < rowStarts.count, rowStarts[row + 1] == index {
                row += 1
                x = 0
                y += height + spacing
            }
            frames[tab.id] = NSRect(x: x, y: y, width: widths[index].width, height: height)
            slots[tab.id] = widths[index]
            x += widths[index].width + spacing
        }
        let width = mode == .wrap ? max(0, available) : max(0, x - spacing)
        document.setFrameSize(NSSize(width: width, height: y + height))
    }

    private func tab(for id: UUID) -> PaneTab? {
        guard let index = indexByID[id], tabs.indices.contains(index) else { return nil }
        return tabs[index]
    }

    @objc private func didScroll() { updateVisible() }

    private func updateVisible() {
        let viewport = scroll.contentView.bounds
        let indices: Range<Int>
        if tabs.isEmpty || viewport.isEmpty {
            indices = 0..<0
        } else if mode == .wrap {
            let stride = TabStripMetrics.wrapRowHeight + TabStripMetrics.interTabSpacing
            let start = min(max(0, Int(viewport.minY / stride)), rowStarts.count)
            let end = min(max(start, Int(viewport.maxY / stride) + 1), rowStarts.count)
            indices = (start < rowStarts.count ? rowStarts[start] : tabs.count)..<(end < rowStarts.count ? rowStarts[end] : tabs.count)
        } else {
            let start = firstIndex { $0.maxX > viewport.minX }
            let end = firstIndex { $0.minX >= viewport.maxX }
            indices = start..<max(start, end)
        }
        var wanted = Set(indices.map { tabs[$0].id })
        if let drag { wanted.insert(drag.id) }
        for id in Array(cells.keys) where !wanted.contains(id) && cells[id]?.isRenaming != true { recycle(id) }
        visibleKeys = indices.map { tabs[$0].id }
        for id in wanted {
            guard let tab = tab(for: id), let frame = frames[id] else { continue }
            let cell: NativeHeaderTabView
            if let existing = cells[id] { cell = existing }
            else {
                cell = reuse.popLast() ?? NativeHeaderTabView()
                bind(cell, id: id)
                document.addSubview(cell)
                cells[id] = cell
            }
            cell.frame = frame
            cell.alphaValue = id == drag?.id ? 0.12 : 1
            configure(cell, tab: tab)
        }
        if let selected, wanted.contains(selected), let frame = frames[selected], selected != drag?.id {
            glass.frame = frame
            glass.isHidden = false
        } else { glass.isHidden = true }
        updateFade(viewport)
        updateIconTimer()
    }

    private func firstIndex(where matches: (NSRect) -> Bool) -> Int {
        var low = 0
        var high = tabs.count
        while low < high {
            let mid = (low + high) / 2
            if let frame = frames[tabs[mid].id], matches(frame) { high = mid } else { low = mid + 1 }
        }
        return low
    }

    private func revealSelection() {
        guard let selected, let frame = frames[selected] else { return }
        scroll.reveal(frame, vertical: mode == .wrap)
    }

    private func updateFade(_ viewport: NSRect) {
        let vertical = mode == .wrap
        let size = vertical ? viewport.height : viewport.width
        guard size > 0 else { return }
        let leading = (vertical ? viewport.minY : viewport.minX) > 0.5
        let trailing = vertical ? viewport.maxY + 0.5 < document.bounds.height : viewport.maxX + 0.5 < document.bounds.width
        let edge = min(0.24, 16 / size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = scroll.bounds
        fade.startPoint = vertical ? CGPoint(x: 0, y: 1) : .zero
        fade.endPoint = vertical ? CGPoint(x: 0, y: 0) : CGPoint(x: 1, y: 0)
        fade.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge), 1]
        fade.colors = [leading ? NSColor.clear.cgColor : NSColor.black.cgColor, NSColor.black.cgColor,
                       NSColor.black.cgColor, trailing ? NSColor.clear.cgColor : NSColor.black.cgColor]
        CATransaction.commit()
    }

    private func bind(_ cell: NativeHeaderTabView, id: UUID) {
        cell.onSelect = { [weak self] in self?.select(id) }
        cell.onClose = { [weak self] in
            guard let self, let tab = tab(for: id) else { return }
            project?.close(tab)
        }
        cell.onDrag = { [weak self] start, event in self?.dragTab(id, start: start, event: event) }
        cell.onRelease = { [weak self] in self?.endDrag(commit: true) }
        cell.onRename = { [weak self] name in self?.tab(for: id)?.customName = name }
        cell.onMenu = { [weak self] in self?.makeTabMenu(id) }
    }

    private func configure(_ cell: NativeHeaderTabView, tab: PaneTab) {
        var running = false
        if case .session(let session) = tab.focusedContent {
            running = manager.isRightSidebarCommandRunning(sessionID: session.id)
        }
        cell.configure(tab: tab, selected: tab.id == selected, iconOnly: slots[tab.id]?.iconOnly == true,
                       dragging: drag != nil, running: running)
    }

    private func recycle(_ id: UUID) {
        guard let cell = cells.removeValue(forKey: id) else { return }
        cell.removeFromSuperview()
        cell.reset()
        if reuse.count < 40 { reuse.append(cell) }
    }

    private func recycleAll() {
        for id in Array(cells.keys) { recycle(id) }
        widthsNeedRefresh = true
    }

    private func select(_ id: UUID) {
        guard let project, tab(for: id) != nil else { return }
        pendingSelection = id == project.selectedTabID ? nil : id
        selected = id
        requestedScroll = true
        widthsNeedRefresh = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        project.selectTab(id, paintChrome: false)
    }

    private func updateIconTimer() {
        let needed = window != nil && visibleKeys.contains { cells[$0]?.isTerminal == true }
        if needed, icons == nil {
            let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in self?.refreshIconsOnMain() }
            RunLoop.main.add(timer, forMode: .common)
            icons = timer
        } else if !needed {
            icons?.invalidate()
            icons = nil
        }
    }

    nonisolated private func refreshIconsOnMain() {
        assumeMainActor {
            for id in visibleKeys {
                if let cell = cells[id], let tab = tab(for: id) { configure(cell, tab: tab) }
            }
        }
    }

    private func dragTab(_ id: UUID, start: NSPoint, event: NSEvent) {
        guard let project, let tab = tab(for: id), let frame = frames[id], let parent = superview else { return }
        let point = convert(event.locationInWindow, from: nil)
        if drag == nil {
            let origin = convert(frame.origin, from: document)
            let initial = convert(start, from: nil)
            drag = Drag(id: id, grab: NSPoint(x: initial.x - origin.x, y: initial.y - origin.y),
                        sourceFrame: NSRect(origin: origin, size: frame.size), slots: slots)
            splitDrag.begin(sourceTabID: id)
            let preview = HeaderDragPreview()
            preview.cell.configure(tab: tab, selected: id == selected, iconOnly: slots[id]?.iconOnly == true,
                                   dragging: true, running: false)
            parent.addSubview(preview, positioned: .above, relativeTo: self)
            ghost = preview
        }
        guard let drag, drag.id == id else { return }
        let isStripDrag = id == project.selectedTabID || point.y <= scroll.frame.maxY + 20
        let y = isStripDrag && mode != .wrap ? drag.sourceFrame.minY : point.y - drag.grab.y
        ghost?.frame = NSRect(origin: parent.convert(NSPoint(x: point.x - drag.grab.x, y: y), from: self),
                              size: drag.sourceFrame.size)
        NSCursor.closedHand.set()
        if isStripDrag {
            splitDrag.setDropTarget(paneID: nil, edge: nil)
            let location = document.convert(point, from: self)
            if let target = reorderTarget(id, at: location) { project.moveTab(id, to: target); sync(); layoutSubtreeIfNeeded() }
            scroll.scrollAtEdge(point: scroll.convert(point, from: self), vertical: mode == .wrap)
        } else if tab.diffs.isEmpty, let active = project.selectedTab, active.canSplit,
                  let (paneID, dropFrame) = splitDrag.paneFrames.first(where: { $0.value.contains(point) }),
                  let pane = active.allPanes.first(where: { $0.id == paneID }), !pane.content.isDiff {
            splitDrag.setDropTarget(paneID: paneID, edge: PaneDropEdge.nearest(at: point, in: dropFrame))
        } else {
            splitDrag.setDropTarget(paneID: nil, edge: nil)
            if splitDrag.paneFrames.values.contains(where: { $0.contains(point) }) { NSCursor.operationNotAllowed.set() }
        }
        updateVisible()
    }

    private func reorderTarget(_ id: UUID, at point: NSPoint) -> UUID? {
        guard let sourceIndex = indexByID[id], let source = frames[id] else { return nil }
        // Crossing a neighboring midpoint triggers one move; a small dead zone stabilizes reorder under the pointer.
        if mode == .wrap, let target = visibleKeys.first(where: { key in
            guard key != id, let frame = frames[key], frame.contains(point) else { return false }
            if abs(source.midY - frame.midY) > 2 { return true }
            return frame.midX > source.midX ? point.x > frame.midX + 6 : point.x < frame.midX - 6
        }) { return target }
        if sourceIndex + 1 < tabs.count {
            let next = tabs[sourceIndex + 1].id
            if let frame = frames[next], abs(source.midY - frame.midY) <= 2, point.x > frame.midX + 6 { return next }
        }
        if sourceIndex > 0 {
            let previous = tabs[sourceIndex - 1].id
            if let frame = frames[previous], abs(source.midY - frame.midY) <= 2, point.x < frame.midX - 6 { return previous }
        }
        return nil
    }

    private func endDrag(commit: Bool) {
        guard let drag else { return }
        let target = splitDrag.dropTarget
        if !commit { cells[drag.id]?.cancelPointerDrag() }
        self.drag = nil
        ghost?.removeFromSuperview()
        ghost = nil
        splitDrag.end()
        if commit, let target { project?.mergeTab(drag.id, toward: target.edge, of: target.paneID) }
        NSCursor.arrow.set()
        widthsNeedRefresh = true
        needsLayout = true
    }

    private func makeTabMenu(_ id: UUID) -> NSMenu? {
        guard let project, let tab = tab(for: id) else { return nil }
        return HeaderTabMenu.make(project: project, tab: tab) { [weak self] in
            // Give AppKit a turn to finish tracking the context menu before moving keyboard focus.
            Task { @MainActor [weak self] in self?.cells[id]?.beginRename() }
        }
    }

    private func toggleList() {
        if let listPopover, listPopover.isShown { listPopover.performClose(nil); return }
        guard let project else { return }
        let popover = NSPopover()
        let controller = NativeHeaderTabListController(project: project)
        controller.onSelect = { [weak self, weak popover] id in self?.select(id); popover?.performClose(nil) }
        controller.onClose = { [weak self] in self?.updateAppearance() }
        popover.contentViewController = controller
        popover.behavior = .transient
        listPopover = popover
        popover.show(relativeTo: list.bounds, of: list, preferredEdge: .minY)
        updateAppearance()
    }
}

private final class FlippedHeaderView: NSView { override var isFlipped: Bool { true } }

private final class HeaderDragPreview: NSView {
    let cell = NativeHeaderTabView()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = Theme.background.withAlphaComponent(0.93).cgColor
        layer?.shadowOpacity = 0.22
        layer?.shadowRadius = 7
        layer?.shadowOffset = NSSize(width: 0, height: -2)
        addSubview(cell)
        cell.autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() { super.layout(); cell.frame = bounds }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class HeaderTabScrollView: NSScrollView {
    var horizontal = true
    override func scrollWheel(with event: NSEvent) {
        let offset = contentView.bounds.origin
        if horizontal {
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            scrollContent(to: NSPoint(x: offset.x - delta, y: 0))
        } else {
            scrollContent(to: NSPoint(x: 0, y: offset.y - event.scrollingDeltaY))
        }
    }

    func reveal(_ frame: NSRect, vertical: Bool) {
        let viewport = contentView.bounds
        let leading = vertical ? frame.minY : frame.minX
        let trailing = vertical ? frame.maxY : frame.maxX
        let offset = vertical ? viewport.minY : viewport.minX
        let length = vertical ? viewport.height : viewport.width
        let edge = min(16, max(0, (length - (trailing - leading)) / 2))
        let next = leading < offset + edge ? leading - edge : max(offset, trailing + edge - length)
        scrollContent(to: vertical ? NSPoint(x: 0, y: next) : NSPoint(x: next, y: 0))
    }

    func scrollAtEdge(point: NSPoint, vertical: Bool) {
        let coordinate = vertical ? bounds.height - point.y : point.x
        let span = vertical ? bounds.height : bounds.width
        guard coordinate >= -12, coordinate <= span + 12 else { return }
        let delta: CGFloat = coordinate < 14 ? -12 : (coordinate > span - 14 ? 12 : 0)
        guard delta != 0 else { return }
        let origin = contentView.bounds.origin
        scrollContent(to: vertical ? NSPoint(x: 0, y: origin.y + delta) : NSPoint(x: origin.x + delta, y: 0))
    }

    private func scrollContent(to origin: NSPoint) {
        let maximum = documentView?.bounds.size ?? .zero
        let clamped = NSPoint(x: max(0, min(origin.x, maximum.width - contentView.bounds.width)),
                              y: max(0, min(origin.y, maximum.height - contentView.bounds.height)))
        guard clamped != contentView.bounds.origin else { return }
        contentView.scroll(to: clamped)
        reflectScrolledClipView(contentView)
    }
}

private final class HeaderActionButton: NSButton {
    var onInvoke: () -> Void = {}
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title = ""
        isBordered = false
        imagePosition = .imageOnly
        target = self
        action = #selector(invoke)
        focusRingType = .none
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ symbol: String, label: String, active: Bool) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        contentTintColor = active ? Theme.cursor : Theme.secondaryForeground
        setAccessibilityLabel(label)
        toolTip = label
    }
    @objc private func invoke() { onInvoke() }
}
