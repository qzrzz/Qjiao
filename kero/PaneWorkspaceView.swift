import AppKit
import Combine

/// 内容只接收所属 pane 的操作，避免菜单误操作上一次聚焦的 pane。
struct PaneContentActions {
    var onFocused: () -> Void = {}
    var onSplit: (PaneDropEdge) -> Void = { _ in }
    var onNewBrowserTab: (String?) -> Void = { _ in }
    var onNewBrowserPane: (String?) -> Void = { _ in }
    var onNewFileTab: (String) -> Void = { _ in }
    var onNewFilePane: (String) -> Void = { _ in }
    var onClose: (() -> Void)?
}

/// 迁移中的内容适配遵循同一生命周期；尺寸变化不重新创建内容。
@MainActor
protocol PaneContentSurface: AnyObject {
    var surfaceView: NSView { get }
    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions)
    func setVisible(_ visible: Bool)
}

extension PaneContentSurface {
    func setVisible(_ visible: Bool) {}
}

/// 递归布局只计算 frame；分隔条拖动期间不发布模型变化、不进入 SwiftUI 布局。
@MainActor
final class PaneWorkspaceView: NSView {
    typealias SurfaceFactory = (PaneContent, Bool, Bool, PaneContentActions) -> any PaneContentSurface
    override var isFlipped: Bool { true }

    private(set) var tab: PaneTab?
    private var splitDrag: TabSplitDragController?
    var globalOrigin: CGPoint = .zero { didSet { reportFrames() } }
    var actions = PaneContentActions()
    var onClosePane: ((PaneContent) -> Void)?
    var makeSurface: SurfaceFactory?
    private var subscriptions = Set<AnyCancellable>()
    private var tiles: [UUID: PaneTileView] = [:]
    /// 已访问的 Diff tile 保持在当前窗口，切换标签只改变可见性。
    private var parkedDiffTiles: [UUID: PaneTileView] = [:]
    private var openDiffIDs: Set<UUID> = []
    private var dividers: [UUID: PaneDividerView] = [:]
    private var placements: [UUID: CGRect] = [:]
    private var pendingUpdate = false
    private var dragLayout: PaneNode?
    private var resizeBaseline: (id: UUID, fraction: CGFloat)?
    private var movingPaneID: UUID?
    private var moveTarget: (id: UUID, edge: PaneDropEdge)?
    private let thumbnail = PaneDragThumbnailView()
    private let gap: CGFloat = 10

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        thumbnail.isHidden = true
        thumbnail.wantsLayer = true
        thumbnail.alphaValue = 0.9
        thumbnail.layer?.shadowColor = NSColor.black.cgColor
        thumbnail.layer?.shadowOpacity = 0.35
        thumbnail.layer?.shadowRadius = 14
        thumbnail.layer?.shadowOffset = NSSize(width: 0, height: -6)
        addSubview(thumbnail)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(tab: PaneTab?, splitDrag: TabSplitDragController, openDiffIDs: Set<UUID> = []) {
        self.openDiffIDs = openDiffIDs
        for (id, tile) in parkedDiffTiles where !openDiffIDs.contains(tile.contentID) {
            tile.removeFromSuperview()
            parkedDiffTiles.removeValue(forKey: id)
        }
        guard self.tab !== tab || self.splitDrag !== splitDrag else {
            reconcile()
            return
        }
        clearActiveTab(parkDiffs: true)
        self.tab = tab
        self.splitDrag = splitDrag
        guard let tab else { return }
        tab.objectWillChange.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        AppSettings.shared.objectWillChange.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        Theme.changes.objectWillChange.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        L10n.shared.objectWillChange.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        splitDrag.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.updateHighlights() }
        }.store(in: &subscriptions)
        reconcile()
    }

    func detach() {
        clearActiveTab(parkDiffs: false)
        for tile in parkedDiffTiles.values { tile.removeFromSuperview() }
        parkedDiffTiles.removeAll()
        openDiffIDs.removeAll()
    }

    private func clearActiveTab(parkDiffs: Bool) {
        subscriptions.removeAll()
        cancelInteractions()
        for (id, tile) in tiles {
            retire(tile, id: id, parkDiffs: parkDiffs)
        }
        for divider in dividers.values { divider.removeFromSuperview() }
        tiles.removeAll()
        dividers.removeAll()
        placements.removeAll()
        splitDrag?.paneFrames = [:]
        tab = nil
        splitDrag = nil
    }

    private func retire(_ tile: PaneTileView, id: UUID, parkDiffs: Bool) {
        tile.surface.setVisible(false)
        if parkDiffs, tile.isDiff, openDiffIDs.contains(tile.contentID) {
            tile.isHidden = true
            parkedDiffTiles.updateValue(tile, forKey: id)?.removeFromSuperview()
        } else {
            tile.removeFromSuperview()
        }
    }

    private func scheduleUpdate() {
        guard !pendingUpdate else { return }
        pendingUpdate = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingUpdate = false
            self.reconcile()
        }
    }

    private func contentActions(for pane: Pane) -> PaneContentActions {
        let focus = { [weak self] in
            guard let tab = self?.tab, tab.focusedPaneID != pane.id else { return }
            tab.focusedPaneID = pane.id
        }
        var result = actions
        let source = actions
        result.onFocused = focus
        result.onSplit = { edge in focus(); source.onSplit(edge) }
        result.onNewBrowserTab = { url in focus(); source.onNewBrowserTab(url) }
        result.onNewBrowserPane = { url in focus(); source.onNewBrowserPane(url) }
        result.onNewFileTab = { path in focus(); source.onNewFileTab(path) }
        result.onNewFilePane = { path in focus(); source.onNewFilePane(path) }
        if let close = onClosePane, tab?.hasMultiplePanes == true {
            result.onClose = { focus(); close(pane.content) }
        } else { result.onClose = nil }
        return result
    }

    private func reconcile() {
        guard let tab, let makeSurface else { return }
        if tab.isZoomed { cancelInteractions() }
        let desired = Set(tab.allPanes.map(\.id))
        for id in Array(tiles.keys) where !desired.contains(id) {
            if let tile = tiles.removeValue(forKey: id) { retire(tile, id: id, parkDiffs: true) }
        }
        for pane in tab.allPanes {
            let visible = !tab.isZoomed || !tab.hasMultiplePanes || pane.id == tab.focusedPaneID
            let paneActions = contentActions(for: pane)
            if let tile = tiles[pane.id], tile.contentID != pane.content.id {
                retire(tile, id: pane.id, parkDiffs: true)
                tiles.removeValue(forKey: pane.id)
            }
            if tiles[pane.id] == nil, visible, let parked = parkedDiffTiles.removeValue(forKey: pane.id) {
                if parked.contentID == pane.content.id { tiles[pane.id] = parked }
                else { parked.removeFromSuperview() }
            }
            if tiles[pane.id] == nil, visible {
                let focused = pane.id == tab.focusedPaneID
                let surface = makeSurface(pane.content, focused, tab.hasMultiplePanes, paneActions)
                let tile = PaneTileView(pane: pane, surface: surface)
                tile.header.onMove = { [weak self] point in self?.movePane(pane.id, to: point) }
                tile.header.onMoveEnded = { [weak self] in self?.finishPaneMove() }
                tile.header.onMoveCancelled = { [weak self] in self?.cancelInteractions() }
                tiles[pane.id] = tile
                addSubview(tile, positioned: .below, relativeTo: thumbnail)
            }
            guard let tile = tiles[pane.id] else { continue }
            tile.isHidden = !visible
            tile.surface.setVisible(visible)
            guard visible else { continue }
            tile.configure(
                focused: pane.id == tab.focusedPaneID,
                multiple: tab.hasMultiplePanes,
                showsHeader: AppSettings.shared.showPaneHeaders,
                allowsMove: !tab.isZoomed,
                actions: paneActions
            )
        }
        needsLayout = true
        updateHighlights()
    }

    override func layout() {
        super.layout()
        guard let tab else { return }
        let rect = tab.hasMultiplePanes ? bounds.insetBy(dx: gap, dy: gap) : bounds
        let geometry: PaneLayoutGeometry
        if tab.isZoomed, tab.hasMultiplePanes, let pane = tab.focusedPane {
            geometry = PaneLayoutGeometry(panes: [PanePlacement(pane: pane, frame: rect)], dividers: [])
        } else {
            geometry = (dragLayout ?? tab.layout).geometry(in: rect, gap: gap)
        }
        placements = Dictionary(uniqueKeysWithValues: geometry.panes.map { ($0.pane.id, $0.frame) })
        for placement in geometry.panes { tiles[placement.pane.id]?.frame = placement.frame }
        let desired = Set(geometry.dividers.map(\.id))
        for id in Array(dividers.keys) where !desired.contains(id) {
            dividers.removeValue(forKey: id)?.removeFromSuperview()
        }
        for placement in geometry.dividers {
            let divider: PaneDividerView
            if let existing = dividers[placement.id] { divider = existing }
            else {
                divider = PaneDividerView()
                dividers[placement.id] = divider
                addSubview(divider, positioned: .below, relativeTo: thumbnail)
            }
            divider.axis = placement.axis
            divider.frame = placement.frame
            divider.onChanged = { [weak self] translation in
                self?.resize(placement.id, translation: translation, available: placement.availableLength)
            }
            divider.onEnded = { [weak self] in self?.finishResize() }
            divider.onCancelled = { [weak self] in self?.cancelInteractions() }
            window?.invalidateCursorRects(for: divider)
        }
        reportFrames()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey), name: NSWindow.didResignKeyNotification, object: window)
        }
        if window == nil { cancelInteractions() }
    }

    @objc private func windowResignedKey(_ notification: Notification) { cancelInteractions() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let result = super.hitTest(point)
        return result === self ? nil : result
    }

    private func reportFrames() {
        splitDrag?.paneFrames = placements.mapValues { $0.offsetBy(dx: globalOrigin.x, dy: globalOrigin.y) }
    }

    func resize(_ id: UUID, translation: CGFloat, available: CGFloat) {
        guard available > 0, let tab, !tab.isZoomed else { return }
        if resizeBaseline?.id != id {
            guard let fraction = tab.layout.fraction(of: id) else { return }
            resizeBaseline = (id, fraction)
        }
        guard let baseline = resizeBaseline else { return }
        let fraction = min(0.9, max(0.1, baseline.fraction + translation / available))
        dragLayout = tab.layout.settingFraction(of: id, to: fraction)
        needsLayout = true
    }

    func finishResize() {
        if let dragLayout { tab?.layout = dragLayout }
        dragLayout = nil
        resizeBaseline = nil
        needsLayout = true
    }

    func cancelInteractions() {
        let wasInteracting = movingPaneID != nil || resizeBaseline != nil
        dragLayout = nil
        resizeBaseline = nil
        movingPaneID = nil
        moveTarget = nil
        thumbnail.isHidden = true
        for tile in tiles.values { tile.alphaValue = 1; tile.header.cancelDrag() }
        for divider in dividers.values { divider.cancelDrag() }
        if wasInteracting { NSCursor.arrow.set() }
        updateHighlights()
        needsLayout = true
    }

    private func movePane(_ sourceID: UUID, to windowPoint: CGPoint) {
        guard let tab, !tab.isZoomed else { return }
        let point = convert(windowPoint, from: nil)
        if movingPaneID != sourceID {
            movingPaneID = sourceID
            let content = tab.allPanes.first { $0.id == sourceID }?.content
            thumbnail.image = content.flatMap { snapshot(of: $0) }
            thumbnail.title = content?.title ?? ""
        }
        if let (id, frame) = placements.first(where: { $0.key != sourceID && $0.value.contains(point) }) {
            moveTarget = (id, PaneDropEdge.nearest(at: point, in: frame))
            NSCursor.closedHand.set()
        } else {
            moveTarget = nil
            NSCursor.operationNotAllowed.set()
        }
        let sourceSize = placements[sourceID]?.size ?? NSSize(width: 220, height: 160)
        let scale = min(220 / max(sourceSize.width, 1), 160 / max(sourceSize.height, 1))
        let size = NSSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        thumbnail.frame = NSRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        thumbnail.isHidden = false
        tiles[sourceID]?.alphaValue = 0.55
        updateHighlights()
    }

    private func finishPaneMove() {
        if let sourceID = movingPaneID, let target = moveTarget {
            tab?.movePane(sourceID, target.edge, of: target.id)
        }
        cancelInteractions()
        NSCursor.arrow.set()
    }

    private func updateHighlights() {
        for (id, tile) in tiles {
            if moveTarget?.id == id { tile.dropEdge = moveTarget?.edge }
            else if let splitDrag, splitDrag.sourceTabID != tab?.id, splitDrag.dropTarget?.paneID == id {
                tile.dropEdge = splitDrag.dropTarget?.edge
            } else { tile.dropEdge = nil }
        }
    }

    private func snapshot(of content: PaneContent) -> NSImage? {
        switch content {
        case .session(let session): return session.terminalView.paneSnapshot()
        case .file(let file): return file.editorView?.paneSnapshot()
        case .browser(let browser): return browser.webView.paneSnapshot()
        case .diff: return nil
        }
    }
}

/// 鼠标位移使用窗口坐标，避免分隔条自身移动导致反馈抖动。
final class PaneDividerView: NSView {
    var axis: PaneSplitAxis = .horizontal
    var onChanged: ((CGFloat) -> Void)?
    var onEnded: (() -> Void)?
    var onCancelled: (() -> Void)?
    private var start: CGPoint?
    override var acceptsFirstResponder: Bool { false }
    func cancelDrag() { start = nil }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: axis == .horizontal ? .resizeLeftRight : .resizeUpDown)
    }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        onChanged?(axis == .horizontal ? event.locationInWindow.x - start.x : start.y - event.locationInWindow.y)
    }
    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        onEnded?()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, start != nil { start = nil; onCancelled?() }
    }
}

private final class PaneTileView: NSView {
    override var isFlipped: Bool { true }
    let contentID: UUID
    let surface: any PaneContentSurface
    let header = PaneHeaderStrip()
    private let decoration = PaneDecorationView()
    let isDiff: Bool
    private var headerHeight: CGFloat = 0
    private var titleSubscription: AnyCancellable?
    var dropEdge: PaneDropEdge? {
        didSet { decoration.dropEdge = dropEdge; decoration.needsDisplay = true }
    }

    init(pane: Pane, surface: any PaneContentSurface) {
        contentID = pane.content.id
        self.surface = surface
        isDiff = pane.content.isDiff
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(surface.surfaceView)
        addSubview(header)
        addSubview(decoration)
        switch pane.content {
        case .session(let session): observeTitle(session, content: pane.content)
        case .file(let file): observeTitle(file, content: pane.content)
        case .browser(let browser): observeTitle(browser, content: pane.content)
        case .diff(let diff): observeTitle(diff, content: pane.content)
        }
        header.title = Self.headerTitle(for: pane.content)
        header.symbol = pane.content.systemImage
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func headerTitle(for content: PaneContent) -> String {
        switch content {
        case .session(let session):
            return session.title.isEmpty ? (session.currentDirectoryPath as NSString).lastPathComponent : session.title
        case .browser(let browser):
            return browser.title.isEmpty ? browser.urlString : browser.title
        case .file, .diff: return content.title
        }
    }

    private func observeTitle<Model: ObservableObject>(_ model: Model, content: PaneContent) {
        titleSubscription = model.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.header.title = Self.headerTitle(for: content) }
        }
    }

    func configure(focused: Bool, multiple: Bool, showsHeader: Bool, allowsMove: Bool, actions: PaneContentActions) {
        headerHeight = multiple && showsHeader ? 24 : 0
        header.isHidden = !multiple || (!showsHeader && !allowsMove)
        header.compact = !showsHeader
        header.focused = focused
        header.allowsMove = allowsMove
        header.actions = actions
        decoration.focused = focused
        decoration.multiple = multiple
        decoration.needsDisplay = true
        surface.update(isFocused: focused, hasMultiplePanes: multiple, actions: actions)
        layer?.cornerRadius = multiple ? 6 : 0
        layer?.masksToBounds = multiple
        needsLayout = true
    }

    override func layout() {
        super.layout()
        surface.surfaceView.frame = NSRect(x: 0, y: headerHeight, width: bounds.width, height: max(0, bounds.height - headerHeight))
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight > 0 ? headerHeight : 8)
        decoration.frame = bounds
    }
}

private final class PaneDecorationView: NSView {
    override var isFlipped: Bool { true }
    var focused = false
    var multiple = false
    var dropEdge: PaneDropEdge?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        if multiple {
            let width: CGFloat = focused ? 1.5 : 1
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2), xRadius: 6, yRadius: 6)
            (focused ? Theme.cursor.withAlphaComponent(0.85) : NSColor.labelColor.withAlphaComponent(0.06)).setStroke()
            ring.lineWidth = width
            ring.stroke()
        }
        if let dropEdge {
            var rect = bounds
            switch dropEdge {
            case .left: rect.size.width /= 2
            case .right: rect.origin.x += rect.width / 2; rect.size.width /= 2
            case .top: rect.size.height /= 2
            case .bottom: rect.origin.y += rect.height / 2; rect.size.height /= 2
            }
            let highlight = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            Theme.cursor.withAlphaComponent(0.18).setFill()
            highlight.fill()
            Theme.cursor.setStroke()
            highlight.lineWidth = 2
            highlight.stroke()
        }
    }
}

private final class PaneHeaderStrip: NSView {
    override var isFlipped: Bool { true }
    var title = "" { didSet { titleLabel.stringValue = title } }
    var symbol = "terminal" { didSet { icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) } }
    var compact = false
    var focused = false
    var allowsMove = true
    var actions = PaneContentActions()
    var onMove: ((CGPoint) -> Void)?
    var onMoveEnded: (() -> Void)?
    var onMoveCancelled: (() -> Void)?
    private let titleLabel = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let rightButton = NSButton()
    private let downButton = NSButton()
    private let closeButton = NSButton()
    private var tracking: NSTrackingArea?
    private var hovered = false
    private var start: CGPoint?
    private var dragging = false
    func cancelDrag() { start = nil; dragging = false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        addSubview(icon)
        addSubview(titleLabel)
        for (button, symbol, action) in [
            (rightButton, "square.split.1x2", #selector(splitRight)),
            (downButton, "square.split.2x1", #selector(splitDown)),
            (closeButton, "xmark", #selector(closePane)),
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.isBordered = false
            button.target = self
            button.action = action
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        icon.isHidden = compact
        titleLabel.isHidden = compact
        layer?.backgroundColor = compact ? NSColor.clear.cgColor : Theme.background.withAlphaComponent(focused ? 0.9 : 0.6).cgColor
        titleLabel.textColor = focused ? .labelColor : .secondaryLabelColor
        titleLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: focused ? .semibold : .regular)
        let showButtons = !compact && (hovered || focused)
        rightButton.isHidden = !showButtons
        downButton.isHidden = !showButtons
        closeButton.isHidden = !showButtons || actions.onClose == nil
        let buttons = [rightButton, downButton, closeButton].filter { !$0.isHidden }
        var x = bounds.width - 4
        for button in buttons.reversed() {
            x -= 24
            button.frame = NSRect(x: x, y: 1, width: 24, height: 22)
        }
        icon.frame = NSRect(x: 8, y: 6, width: 12, height: 12)
        titleLabel.frame = NSRect(x: 26, y: 4, width: max(0, x - 30), height: 16)
        rightButton.toolTip = L10n.t("Split Right (⌘D)")
        downButton.toolTip = L10n.t("Split Down (⇧⌘D)")
        closeButton.toolTip = L10n.t("Close Pane")
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        if compact && hovered {
            let text: NSString = "•••"
            text.draw(at: NSPoint(x: bounds.midX - 9, y: -3), withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.secondaryLabelColor])
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsLayout = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsLayout = true }
    override func cursorUpdate(with event: NSEvent) { if allowsMove { NSCursor.openHand.set() } }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow; actions.onFocused() }
    override func mouseDragged(with event: NSEvent) {
        guard allowsMove, let start else { return }
        if !dragging, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) < 4 { return }
        dragging = true
        onMove?(event.locationInWindow)
    }
    override func mouseUp(with event: NSEvent) {
        start = nil
        if dragging { dragging = false; onMoveEnded?() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, dragging { dragging = false; start = nil; onMoveCancelled?() }
    }
    @objc private func splitRight() { actions.onSplit(.right) }
    @objc private func splitDown() { actions.onSplit(.bottom) }
    @objc private func closePane() { actions.onClose?() }
}

private final class PaneDragThumbnailView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var title = "" { didSet { needsDisplay = true } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        Theme.background.setFill()
        bounds.fill()
        if let image { image.draw(in: bounds) }
        else {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byTruncatingMiddle
            (title as NSString).draw(in: bounds.insetBy(dx: 12, dy: max(0, bounds.height / 2 - 8)), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
        }
        NSGraphicsContext.restoreGraphicsState()
        Theme.cursor.setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
}

extension NSView {
    func paneSnapshot() -> NSImage? {
        guard bounds.width > 0, bounds.height > 0, let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }
}
