import AppKit
import Combine

/// 居中玻璃面板只挂载可见卡片，方向键浏览和终端快照更新由本地视图处理。
final class NativeTabSwitcherView: NSView {
    let controller = TabSwitcherController()
    private(set) var tabs: [PaneTab] = []
    private let glass = NSGlassEffectView()
    private let scroll = NSScrollView()
    private let document = TabSwitcherDocument()
    private weak var manager: TerminalManager?
    private var monitor: Any?
    private var windowObservers: [NSObjectProtocol] = []
    private var projectObservation: AnyCancellable?
    private var cards: [Int: NativeTabSwitcherCard] = [:]
    private var reusable: [NativeTabSwitcherCard] = []
    private var previewTabIDs: [UUID] = []
    private var iconTimer: Timer?
    private var columns = 1
    private var lastDocumentSize = NSSize.zero
    private let inset: CGFloat = 8
    private let cardSize = NSSize(width: 194, height: 169)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        glass.cornerRadius = 26
        if #available(macOS 27, *) { glass.effectIsInteractive = true }
        glass.setAccessibilityElement(true)
        glass.setAccessibilityRole(.group)
        scroll.documentView = document
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)
        glass.contentView = scroll
        glass.isHidden = true
        addSubview(glass)
        controller.onChange = { [weak self] in self?.controllerDidChange($0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(manager: TerminalManager) {
        self.manager = manager
        if controller.isPresented, controller.activeProject !== manager.selectedProject { controller.cancel() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard controller.isPresented else { return nil }
        let local = convert(point, from: superview)
        return glass.frame.contains(local) ? super.hitTest(point) : nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        detach()
        guard let window else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .mouseMoved]) {
            [weak self, weak window] event in
            guard let self, let window, window.isKeyWindow,
                  event.window == nil || event.window === window,
                  let manager else { return event }
            return controller.handle(event, manager: manager) ? nil : event
        }
        windowObservers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in self?.cancelFromMainThreadNotification() })
        windowObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.cancelFromMainThreadNotification() })
    }

    nonisolated private func cancelFromMainThreadNotification() {
        assumeMainActor { controller.cancel() }
    }

    func detach() {
        controller.cancel()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        iconTimer?.invalidate()
    }

    private func controllerDidChange(_ change: TabSwitcherController.Change) {
        switch change {
        case .presentation:
            glass.isHidden = !controller.isPresented
            projectObservation = nil
            iconTimer?.invalidate()
            iconTimer = nil
            if let project = controller.activeProject, controller.isPresented {
                glass.setAccessibilityLabel(L10n.t("Tab switcher"))
                replaceTabs(controller.orderedTabs(in: project))
                projectObservation = project.$tabs.dropFirst().sink { [weak self, weak project] _ in
                    Task { @MainActor [weak self, weak project] in
                        guard let self, let project, controller.activeProject === project else { return }
                        let next = controller.orderedTabs(in: project)
                        if tabs.map(\.id) != next.map(\.id) { replaceTabs(next) }
                    }
                }
            } else {
                tabs = []
                previewTabIDs = []
                for index in Array(cards.keys) { recycleCard(at: index) }
            }
        case .highlight:
            updateHighlights()
            scrollToHighlight()
        case .preview(let id):
            for card in cards.values { card.updateTerminalPreview(controller.terminalPreviews[id], id: id) }
        }
    }

    private func replaceTabs(_ next: [PaneTab]) {
        for index in Array(cards.keys) { recycleCard(at: index) }
        tabs = next
        previewTabIDs = []
        needsLayout = true
        layoutSubtreeIfNeeded()
        scrollToHighlight()
    }

    override func layout() {
        super.layout()
        guard controller.isPresented, !tabs.isEmpty else { return }
        let fitting = max(1, Int((bounds.width - 44 - 2 * inset) / cardSize.width))
        columns = min(5, tabs.count, fitting)
        let rows = (tabs.count + columns - 1) / columns
        let size = NSSize(width: CGFloat(columns) * cardSize.width + inset * 2,
                          height: CGFloat(rows) * cardSize.height + inset * 2)
        let height = min(size.height, max(min(size.height, cardSize.height + inset * 2), bounds.height - 44))
        glass.frame = NSRect(x: floor((bounds.width - size.width) / 2), y: floor((bounds.height - height) / 2),
                            width: size.width, height: height)
        scroll.frame = glass.bounds
        if lastDocumentSize != size {
            lastDocumentSize = size
            document.setFrameSize(size)
        }
        updateVisibleCards()
    }

    @objc private func didScroll() { updateVisibleCards() }

    private func frameForCard(at index: Int) -> NSRect {
        NSRect(x: inset + CGFloat(index % columns) * cardSize.width,
               y: inset + CGFloat(index / columns) * cardSize.height,
               width: cardSize.width, height: cardSize.height)
    }

    private func scrollToHighlight() {
        guard let id = controller.highlightedTabID, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let clip = scroll.contentView
        let current = clip.bounds
        let frame = frameForCard(at: index)
        if current.contains(frame) { return }
        let bottom = max(0, document.bounds.height - current.height)
        let y = min(bottom, max(0, frame.midY - current.height / 2))
        clip.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(clip)
        updateVisibleCards()
    }

    private func recycleCard(at index: Int) {
        guard let card = cards.removeValue(forKey: index) else { return }
        card.removeFromSuperview()
        card.reset()
        if reusable.count < 25 { reusable.append(card) }
    }

    private func updateVisibleCards() {
        guard controller.isPresented, !tabs.isEmpty, let project = controller.activeProject else { return }
        let visible = scroll.contentView.documentVisibleRect
        guard !visible.isEmpty else { return }
        let firstRow = max(0, Int(floor((visible.minY - inset) / cardSize.height)))
        let lastRow = min((tabs.count - 1) / columns, Int(floor((visible.maxY - inset) / cardSize.height)))
        guard firstRow <= lastRow else { return }
        let range = firstRow * columns ..< min(tabs.count, (lastRow + 1) * columns)
        for index in Array(cards.keys) where !range.contains(index) { recycleCard(at: index) }
        for index in range {
            let card: NativeTabSwitcherCard
            if let existing = cards[index] {
                card = existing
            } else {
                card = reusable.popLast() ?? NativeTabSwitcherCard()
                let tab = tabs[index]
                card.configure(tab: tab, index: index, previews: controller.terminalPreviews,
                               commandRunning: { [weak self] in
                                   self?.manager?.isRightSidebarCommandRunning(sessionID: $0) ?? false
                               }, onHover: { [weak self, weak project] in
                                   if let project { self?.controller.highlight(tab.id, in: project) }
                               }, onClick: { [weak self, weak project] in
                                   if let project { self?.controller.select(tab.id, in: project) }
                               })
                cards[index] = card
                document.addSubview(card)
            }
            card.frame = frameForCard(at: index)
            card.setHighlighted(tabs[index].id == controller.highlightedTabID)
        }
        let visibleTabs = Array(tabs[range])
        let ids = visibleTabs.map(\.id)
        if ids != previewTabIDs {
            previewTabIDs = ids
            controller.refreshTerminalPreviews(for: visibleTabs)
            refreshIconTimer()
        }
    }

    private func updateHighlights() {
        for (index, card) in cards where tabs.indices.contains(index) {
            card.setHighlighted(tabs[index].id == controller.highlightedTabID)
        }
    }

    private func refreshIconTimer() {
        let needed = cards.values.contains(where: \.showsTerminal)
        if needed, iconTimer == nil {
            let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
                self?.refreshIconsFromMainThread()
            }
            RunLoop.main.add(timer, forMode: .common)
            iconTimer = timer
        } else if !needed {
            iconTimer?.invalidate()
            iconTimer = nil
        }
    }

    nonisolated private func refreshIconsFromMainThread() { assumeMainActor { refreshIcons() } }

    private func refreshIcons() {
        for card in cards.values where card.showsTerminal { card.refreshIcon() }
    }
}

private final class TabSwitcherDocument: NSView {
    override var isFlipped: Bool { true }
}
