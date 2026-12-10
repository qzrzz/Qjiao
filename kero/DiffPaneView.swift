import AppKit
import Combine

/// 原生容器只更新可见状态。后台标签保留渲染宿主和滚动位置。
final class DiffPaneView: NSView, PaneContentSurface {
    var surfaceView: NSView { self }
    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {}
    func setVisible(_ visible: Bool) { setSelected(visible) }
    override var isFlipped: Bool { true }
    private let diff: DiffTab
    private let toolbar = DiffControlsNSView()
    private let skeleton = NativeDiffSkeleton()
    private let content = NSView()
    private let error = NSTextField(labelWithString: "")
    private let conflict = NSTextField(labelWithString: "")
    private let placeholder = NSTextField(wrappingLabelWithString: "")
    private let symbol = NSImageView()
    private weak var attachedRenderer: NSView?
    private var subscriptions = Set<AnyCancellable>()
    private var selected = false
    private var active = false
    private var pending = false
    private var mountingTask: Task<Void, Never>?

    init(diff: DiffTab) {
        self.diff = diff
        super.init(frame: .zero)
        clipsToBounds = true
        wantsLayer = true
        for view in [error, conflict, toolbar, content] { addSubview(view) }
        for view in [placeholder, symbol, skeleton] { content.addSubview(view) }
        for label in [error, conflict, placeholder] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        }
        error.lineBreakMode = .byTruncatingTail
        error.textColor = .systemOrange
        conflict.textColor = .systemOrange
        placeholder.alignment = .center
        placeholder.textColor = .tertiaryLabelColor
        symbol.contentTintColor = .quaternaryLabelColor
        symbol.setAccessibilityElement(false)

        let publishers = [
            diff.objectWillChange.eraseToAnyPublisher(),
            diff.web.objectWillChange.eraseToAnyPublisher(),
            DiffViewPreferences.shared.objectWillChange.eraseToAnyPublisher(),
            Theme.changes.objectWillChange.eraseToAnyPublisher(),
            AppSettings.shared.$terminalBackgroundOpacity.map { _ in () }.eraseToAnyPublisher(),
            L10n.shared.objectWillChange.eraseToAnyPublisher(),
        ]
        for publisher in publishers {
            publisher.sink { [weak self] in self?.scheduleRefresh() }.store(in: &subscriptions)
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setSelected(_ selected: Bool) {
        self.selected = selected
        updateActivity()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateActivity()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshBackground()
        skeleton.needsDisplay = true
    }
    private func updateActivity() {
        let next = selected && window != nil
        guard active != next else { return }
        active = next
        if active {
            diff.refreshWhenSelected()
            refresh()
        } else {
            mountingTask?.cancel()
            mountingTask = nil
        }
    }
    private func scheduleRefresh() {
        guard !pending else { return }
        pending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pending = false
            if active { refresh() }
        }
    }
    private func refreshBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Theme.background.withAlphaComponent(AppSettings.shared.terminalBackgroundOpacity).cgColor
        }
    }
    private func refresh() {
        refreshBackground()
        error.isHidden = diff.saveError == nil
        error.stringValue = diff.saveError.map { L10n.format("Could not save: %@", $0) } ?? ""
        conflict.isHidden = !diff.isUnmerged
        conflict.stringValue = L10n.t("Unresolved merge conflict") + " · " + L10n.t("Resolve before committing")

        let changed = diff.error == nil && diff.web.oldContent != diff.web.newContent
        toolbar.isHidden = !changed
        if changed {
            let preferences = DiffViewPreferences.shared
            toolbar.update(diffStyle: preferences.diffStyle,
                           isEditing: diff.isEditable && preferences.prefersEditing,
                           canEdit: diff.isEditable,
                           onDiffStyleChange: { [weak diff] style in diff?.setDiffStyle(style) },
                           onEditingChange: { [weak diff] editing in diff?.setEditing(editing) })
        }
        if changed, let renderer = diff.webHostView {
            if renderer.superview !== content {
                renderer.frame = content.bounds
                content.addSubview(renderer, positioned: .below, relativeTo: skeleton)
            }
            attachedRenderer = renderer
        } else if !changed, attachedRenderer?.superview === content {
            attachedRenderer?.removeFromSuperview()
            attachedRenderer = nil
        }
        if changed && active && attachedRenderer == nil && mountingTask == nil {
            mountingTask = Task { @MainActor [weak self] in
                guard let self, active else { return }
                await diff.materializeWebHostView()
                guard !Task.isCancelled else { return }
                mountingTask = nil
                if active { refresh() }
            }
        }
        skeleton.isHidden = changed ? diff.web.isReady && attachedRenderer != nil
                                   : diff.error != nil || !diff.isLoading
        placeholder.isHidden = changed || !skeleton.isHidden
        symbol.isHidden = placeholder.isHidden
        if !placeholder.isHidden {
            if let error = diff.error {
                setPlaceholder(error, icon: "exclamationmark.triangle")
            } else if diff.isUnmerged {
                setPlaceholder("Conflict is still unresolved", icon: "arrow.triangle.merge")
            } else {
                setPlaceholder("No changes", icon: "checkmark.circle")
            }
        }
        skeleton.needsDisplay = true
        needsLayout = true
    }
    private func setPlaceholder(_ message: String, icon: String) {
        placeholder.stringValue = L10n.t(message)
        symbol.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 24, weight: .light))
    }
    override func layout() {
        super.layout()
        var top: CGFloat = 0
        for label in [error, conflict] where !label.isHidden {
            label.frame = NSRect(x: 10, y: top + 4, width: max(0, bounds.width - 20), height: 18)
            top += 26
        }
        if !toolbar.isHidden {
            toolbar.frame = NSRect(x: 0, y: top, width: bounds.width, height: 37)
            top += 37
        }
        content.frame = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        if attachedRenderer?.superview === content { attachedRenderer?.frame = content.bounds }
        skeleton.frame = content.bounds
        symbol.frame = NSRect(x: content.bounds.midX - 16, y: content.bounds.midY + 4, width: 32, height: 32)
        placeholder.frame = NSRect(x: 12, y: max(0, content.bounds.midY - 40), width: max(0, content.bounds.width - 24), height: 40)
    }
}

/// 骨架覆盖仍可绘制的渲染宿主，避免 WebKit 因隐藏而推迟首帧。
private final class NativeDiffSkeleton: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        Theme.background.withAlphaComponent(1).setFill()
        dirtyRect.fill()
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        let indents: [CGFloat] = [0, 18, 18, 18, 36, 36, 18, 0]
        let fractions: [CGFloat] = [0.42, 0.62, 0.30, 0.55, 0.38, 0.50, 0.24, 0.16]
        for row in 0..<24 {
            let y = 16 + CGFloat(row) * 18
            guard y < bounds.height else { break }
            let index = row % fractions.count
            let rect = NSRect(x: 16 + indents[index], y: y, width: bounds.width * fractions[index] * 0.55, height: 9)
            if rect.intersects(dirtyRect) {
                NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            }
        }
    }
}
