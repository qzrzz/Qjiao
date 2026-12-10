import AppKit

final class NativeRightSidebarChrome: NSView {
    struct Tab: Equatable {
        let id: String
        let title: String
        let symbol: String
        let help: String
        var count = 0
    }

    struct Split: Equatable {
        var fraction: Double
        var collapsed: Bool

        static let defaultFraction = 0.70
        static let range = 0.25...0.98

        func heights(available: CGFloat, bar: CGFloat) -> (top: CGFloat, bottom: CGFloat) {
            let barSize = min(bar, available)
            let topLimit = max(0, available - barSize)
            if collapsed { return (topLimit, barSize) }
            let scaled = available * min(Self.range.upperBound, max(Self.range.lowerBound, fraction))
            let top = min(topLimit, max(min(80, topLimit), scaled))
            return (top, available - top)
        }

        func moving(distance: CGFloat, available: CGFloat, bar: CGFloat) -> Split {
            guard available > 0 else { return self }
            let base = collapsed ? Double(max(0, available - bar) / available) : fraction
            let next = min(Self.range.upperBound, max(Self.range.lowerBound, base + distance / available))
            let collapse = available * (1 - next) <= bar + 1
            return Split(fraction: next, collapsed: collapse)
        }
    }

    let topContent = SidebarClipView()
    let bottomContent = SidebarClipView()
    var onTopTab: (String) -> Void = { _ in }
    var onBottomTab: (String) -> Void = { _ in }
    var onToggleBottom: () -> Void = {}
    var onCommitSplit: (Split) -> Void = { _ in }

    private static let gripHeight: CGFloat = 7
    private static let topBarHeight: CGFloat = 48
    private static let bottomBarHeight: CGFloat = 34
    private let backdrop = NSVisualEffectView()
    private let tint = NSView()
    private let border = NSView()
    private let backdropDrag = WindowDragNSView()
    private let topBar = RightSidebarTabBar(segmented: true)
    private let bottomBar = RightSidebarTabBar(segmented: false)
    private let grip = RightSidebarSplitGrip()
    private var split = Split(fraction: Split.defaultFraction, collapsed: false)
    private var dragOrigin: Split?
    private var dragPreview: Split?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        tint.wantsLayer = true
        border.wantsLayer = true
        [backdrop, tint, backdropDrag, border, topContent, bottomContent, topBar, bottomBar, grip].forEach(addSubview)
        topBar.onSelect = { [weak self] in self?.onTopTab($0) }
        bottomBar.onSelect = { [weak self] in self?.onBottomTab($0) }
        bottomBar.onToggle = { [weak self] in self?.onToggleBottom() }
        grip.onStart = { [weak self] in self?.beginSplitDrag() }
        grip.onMove = { [weak self] in self?.moveSplitDrag($0) }
        grip.onEnd = { [weak self] in self?.endSplitDrag() }
        grip.onReset = { [weak self] in
            self?.onCommitSplit(Split(fraction: Split.defaultFraction, collapsed: false))
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func configure(top: [Tab], selectedTop: String, bottom: [Tab], selectedBottom: String, split: Split) {
        topBar.configure(tabs: top, selected: selectedTop, collapsed: false)
        bottomBar.configure(tabs: bottom, selected: selectedBottom, collapsed: split.collapsed)
        if self.split != split {
            self.split = split
            needsLayout = true
        }
    }

    func refreshAppearance() {
        let settings = AppSettings.shared
        let opacity = settings.windowBackgroundOpacity
        backdrop.isHidden = opacity >= 1 && settings.visualEffectAlpha >= 1
        backdrop.material = settings.resolvedVisualEffectMaterial
        backdrop.blendingMode = settings.resolvedVisualEffectBlendingMode
        backdrop.alphaValue = settings.visualEffectAlpha
        backdrop.state = settings.resolvedVisualEffectState ??
            (settings.visualEffectState == "followsApp" ? (NSApp.isActive ? .active : .inactive) : .followsWindowActiveState)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tint.layer?.backgroundColor = Theme.sidebar.withAlphaComponent(opacity).cgColor
            border.layer?.backgroundColor = Theme.sidebar.withAlphaComponent(1).cgColor
        }
        topBar.refreshAppearance()
        bottomBar.refreshAppearance()
        grip.refreshAppearance()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        tint.frame = bounds
        backdropDrag.frame = bounds
        border.frame = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
        let width = max(0, bounds.width - 1)
        let handle = min(Self.gripHeight, bounds.height)
        let available = max(0, bounds.height - handle)
        let (top, bottom) = (dragPreview ?? split).heights(available: available, bar: Self.bottomBarHeight)
        let topBarHeight = min(Self.topBarHeight, top)
        let bottomBarHeight = min(Self.bottomBarHeight, bottom)
        topBar.frame = NSRect(x: 1, y: 0, width: width, height: topBarHeight)
        topContent.frame = NSRect(x: 1, y: topBarHeight, width: width, height: top - topBarHeight)
        grip.frame = NSRect(x: 1, y: top, width: width, height: handle)
        bottomBar.frame = NSRect(x: 1, y: top + handle, width: width, height: bottomBarHeight)
        bottomContent.frame = NSRect(x: 1, y: top + handle + bottomBarHeight, width: width, height: bottom - bottomBarHeight)
    }

    func cancelSplitDrag() {
        guard dragOrigin != nil else { return }
        dragOrigin = nil
        dragPreview = nil
        grip.cancelDrag()
        needsLayout = true
    }

    private func beginSplitDrag() {
        dragOrigin = split
    }

    private func moveSplitDrag(_ distance: CGFloat) {
        guard let dragOrigin else { return }
        dragPreview = dragOrigin.moving(distance: distance, available: max(0, bounds.height - Self.gripHeight),
                                        bar: Self.bottomBarHeight)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func endSplitDrag() {
        let preview = dragPreview
        dragOrigin = nil
        dragPreview = nil
        if let preview { onCommitSplit(preview) }
        needsLayout = true
    }
}

final class SidebarClipView: NSView {
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func mount(_ child: NSView) {
        child.frame = bounds
        child.autoresizingMask = [.width, .height]
        addSubview(child)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let target = super.hitTest(point)
        return target === self ? nil : target
    }
}

private final class RightSidebarTabBar: NSView {
    private let segmented: Bool
    private let drag = RightSidebarBarDrag()
    private let glass = NSGlassEffectView()
    private let buttonsView = NSView()
    private let indicator = NSView()
    private let collapseButton = NativeSidebarButton()
    private var tabs: [NativeRightSidebarChrome.Tab] = []
    private var buttons: [NativeIconTitleButton] = []
    private var selected = ""
    private var selectionMoved = false
    private var collapsed = false
    var onSelect: (String) -> Void = { _ in }
    var onToggle: () -> Void = {}
    override var isFlipped: Bool { true }

    init(segmented: Bool) {
        self.segmented = segmented
        super.init(frame: .zero)
        clipsToBounds = !segmented
        addSubview(drag)
        if segmented {
            glass.cornerRadius = 10
            if #available(macOS 27, *) { glass.effectIsInteractive = true }
            glass.contentView = buttonsView
            addSubview(glass)
        } else {
            addSubview(buttonsView)
            addSubview(collapseButton)
            collapseButton.onInvoke = { [weak self] in self?.onToggle() }
            drag.onDoubleClick = { [weak self] in self?.onToggle() }
        }
        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = 6
        buttonsView.addSubview(indicator)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(tabs next: [NativeRightSidebarChrome.Tab], selected: String, collapsed: Bool) {
        guard tabs != next || self.selected != selected || self.collapsed != collapsed else { return }
        if segmented, !self.selected.isEmpty, self.selected != selected { selectionMoved = true }
        self.selected = selected
        self.collapsed = collapsed
        while buttons.count > next.count { buttons.removeLast().removeFromSuperview() }
        while buttons.count < next.count {
            let button = NativeIconTitleButton()
            buttons.append(button)
            buttonsView.addSubview(button)
        }
        tabs = next
        for (tab, button) in zip(tabs, buttons) {
            button.onInvoke = { [weak self] in self?.onSelect(tab.id) }
        }
        needsLayout = true
        refreshAppearance()
    }

    func refreshAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        glass.tintColor = (dark ? NSColor.black : .white).withAlphaComponent(0.06)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            indicator.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.09).cgColor
        }
        if !segmented {
            collapseButton.configure(collapsed ? "chevron.up" : "chevron.down", label: L10n.t(collapsed ? "Expand" : "Collapse"))
        }
        needsLayout = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        let side = SidebarTabLayout.barHorizontalPadding
        let barWidth = max(0, bounds.width - side * 2)
        drag.frame = bounds
        glass.frame = NSRect(x: side, y: 12, width: barWidth, height: 32)
        buttonsView.frame = segmented ? glass.bounds : NSRect(x: side, y: 3, width: max(0, barWidth - 28), height: 26)
        collapseButton.frame = NSRect(x: bounds.width - side - 24, y: 4, width: 24, height: 24)
        guard !tabs.isEmpty else {
            indicator.isHidden = true
            return
        }
        let selectedIndex = tabs.firstIndex { $0.id == selected }
        let layout = SidebarTabLayout.resolve(items: tabs.map { .init(title: $0.title, badgeCount: $0.count) },
                                               activeIndex: selectedIndex ?? 0, availableWidth: bounds.width,
                                               trailingReserve: segmented ? 0 : 28)
        let slot = barWidth / CGFloat(tabs.count)
        var x: CGFloat = 0
        for (index, tab) in tabs.enumerated() {
            let button = buttons[index]
            let available = segmented ? max(0, slot - 8) : max(0, buttonsView.bounds.width - x)
            let showsTitle = layout.showsTitle(at: index) && SidebarTabLayout.canFitTitle(tab.title, badgeCount: tab.count, availableWidth: available)
            let badge = tab.count > 0 ? (tab.count > 99 ? "99+" : String(tab.count)) : ""
            let text = showsTitle ? tab.title : ""
            button.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.secondarySize, weight: .medium)
            let active = selectedIndex == index
            button.configure(tab.symbol, label: tab.help, active: active, text: text, badge: badge)
            button.setAccessibilityLabel(tab.title)
            button.setAccessibilitySelected(active)
            let height: CGFloat = 24
            let width = segmented ? available : min(available, max(28, button.preferredWidth))
            button.frame = NSRect(x: x + (segmented ? 4 : 0), y: segmented ? 4 : 1, width: width, height: height)
            if active { positionIndicator(at: button.frame) }
            x += segmented ? slot : width + layout.spacing
        }
        indicator.isHidden = selectedIndex == nil
        selectionMoved = false
    }

    private func positionIndicator(at frame: NSRect) {
        if selectionMoved, window != nil, !indicator.isHidden, indicator.frame.width > 0,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.08
                indicator.animator().frame = frame
            }
        } else {
            indicator.frame = frame
        }
    }
}

private final class RightSidebarBarDrag: WindowDragNSView {
    var onDoubleClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let onDoubleClick { onDoubleClick() }
        else { super.mouseDown(with: event) }
    }
}

private final class RightSidebarSplitGrip: NSView {
    private let line = NSView()
    private var start: CGFloat?
    var onStart: () -> Void = {}
    var onMove: (CGFloat) -> Void = { _ in }
    var onEnd: () -> Void = {}
    var onReset: () -> Void = {}

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        line.wantsLayer = true
        addSubview(line)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refreshAppearance() {
        setAccessibilityLabel(L10n.t("Resize right sidebar sections"))
        effectiveAppearance.performAsCurrentDrawingAppearance { line.layer?.backgroundColor = Theme.divider.cgColor }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        line.frame = NSRect(x: 0, y: floor(bounds.midY), width: bounds.width, height: 1)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onReset(); return }
        start = event.locationInWindow.y
        onStart()
    }
    override func mouseDragged(with event: NSEvent) {
        if let start { onMove(start - event.locationInWindow.y) }
    }
    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        onEnd()
    }
    func cancelDrag() { start = nil }
}
