import AppKit
import Combine

/// SVG 预览只响应文本版本变化；隐藏时停止解码，恢复时读取最新内容。
final class SVGPreviewPaneView: NSView {
    let canvas = SVGPreviewCanvas()
    private let glass = NSGlassEffectView()
    private let controls = NSView()
    private let dimensions = NSTextField(labelWithString: "")
    private let warning = NSImageView()
    let fit = HexToolbarActionButton()
    let background = HexToolbarActionButton()
    private let file: FileTab
    private let preferences: UserDefaults
    private var subscriptions = Set<AnyCancellable>()
    private var visible = true
    private(set) var active = false
    private var renderScheduled = false
    private var lastRenderedText: String?
    private(set) var renderCount = 0
    var onFocused: () -> Void = {}

    init(file: FileTab, preferences: UserDefaults = .standard) {
        self.file = file
        self.preferences = preferences
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(canvas)
        glass.cornerRadius = 8
        if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
        glass.contentView = controls
        addSubview(glass)
        dimensions.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        dimensions.textColor = .secondaryLabelColor
        dimensions.usesSingleLineMode = true
        dimensions.lineBreakMode = .byTruncatingTail
        warning.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        warning.contentTintColor = .systemOrange
        fit.onInvoke = { [weak self] in
            guard let self, active else { return }
            focusPreview()
            canvas.toggleFit()
            refreshControls()
        }
        background.image = NSImage(systemSymbolName: "square.on.square.squareshape.controlhandles", accessibilityDescription: nil)
        background.onInvoke = { [weak self] in
            guard let self, active else { return }
            focusPreview()
            makeBackgroundMenu().popUp(positioning: nil, at: NSPoint(x: background.frame.minX, y: 0), in: controls)
        }
        for child in [warning, dimensions, fit, background] { controls.addSubview(child) }
        canvas.onFocused = { [weak self] in self?.onFocused() }
        canvas.onTransformChanged = { [weak self] in self?.refreshControls() }
        file.$textRevision.dropFirst().sink { [weak self] _ in self?.scheduleRender() }.store(in: &subscriptions)
        L10n.shared.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.refreshControls(); self?.canvas.needsDisplay = true }
        }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: preferences)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshBackground() }
            }.store(in: &subscriptions)
        refreshBackground()
        refreshControls()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setVisible(_ visible: Bool) { self.visible = visible; updateActivity() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateActivity() }
    override func viewDidHide() { super.viewDidHide(); updateActivity() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateActivity() }
    private func updateActivity() {
        let next = visible && window != nil && !isHiddenOrHasHiddenAncestor
        guard active != next else { return }
        active = next
        canvas.isActive = next
        if !next, window?.firstResponder === canvas { window?.makeFirstResponder(nil) }
        if next { render(); refreshBackground() }
    }
    private func scheduleRender() {
        guard active, !renderScheduled else { return }
        renderScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            renderScheduled = false
            if active { render() }
        }
    }
    private func render() {
        let text = file.text
        guard lastRenderedText != text else { return }
        lastRenderedText = text
        renderCount += 1
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let image = NSImage(data: Data(text.utf8)), image.isValid,
           image.size.width.isFinite, image.size.height.isFinite,
           image.size.width > 0, image.size.height > 0 {
            canvas.setImage(image, invalid: false)
        } else {
            // 用户尚未写完 XML 时继续显示上一次成功预览。
            canvas.setImage(canvas.image, invalid: true)
        }
        refreshControls()
    }
    private func refreshControls() {
        if let image = canvas.image {
            dimensions.stringValue = String(format: "%.0f × %.0f px", image.size.width, image.size.height)
        } else { dimensions.stringValue = "" }
        dimensions.toolTip = dimensions.stringValue
        warning.isHidden = !canvas.isSyntaxError || canvas.image == nil
        warning.toolTip = L10n.t("Invalid SVG syntax")
        warning.setAccessibilityLabel(warning.toolTip)
        fit.image = NSImage(systemSymbolName: canvas.isFitMode ? "arrow.up.left.and.arrow.down.right" : "aspectratio", accessibilityDescription: nil)
        fit.toolTip = L10n.t(canvas.isFitMode ? "Actual Size" : "Fit Window")
        fit.setAccessibilityLabel(fit.toolTip)
        background.toolTip = L10n.t("Background Mode")
        background.setAccessibilityLabel(background.toolTip)
        canvas.setAccessibilityLabel(canvas.isSyntaxError && canvas.image == nil ? L10n.t("Invalid SVG content") : L10n.t("SVG Preview"))
        needsLayout = true
    }
    private func refreshBackground() {
        canvas.backgroundMode = preferences.string(forKey: "svgPreviewBackgroundMode").flatMap(ImageBackgroundMode.init(rawValue:)) ?? .checkerboard
    }
    func makeBackgroundMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for mode in ImageBackgroundMode.allCases {
            menu.addItem(NativeMenuAction.item(title: mode.title, checked: canvas.backgroundMode == mode) { [weak self] in
                guard let self, active else { return }
                preferences.set(mode.rawValue, forKey: "svgPreviewBackgroundMode")
                refreshBackground()
            })
        }
        return menu
    }
    private func focusPreview() {
        window?.makeFirstResponder(canvas)
        onFocused()
    }
    override func layout() {
        super.layout()
        canvas.frame = bounds
        let labelWidth = min(180, ceil(dimensions.fittingSize.width))
        let warningWidth: CGFloat = warning.isHidden ? 0 : 16
        let preferredWidth = 70 + labelWidth + warningWidth
        let width = min(max(0, bounds.width - 16), preferredWidth)
        glass.frame = NSRect(x: max(0, bounds.width - width - 8), y: max(0, bounds.height - 36), width: width, height: min(28, bounds.height))
        controls.frame = glass.bounds
        var x = max(0, controls.bounds.width - 5)
        for button in [background, fit] {
            let buttonWidth = min(24, max(0, x))
            x -= buttonWidth
            button.frame = NSRect(x: x, y: 2, width: buttonWidth, height: 24)
            x -= 4
        }
        warning.frame = NSRect(x: 6, y: 8, width: warning.isHidden ? 0 : 12, height: 12)
        let start: CGFloat = warning.isHidden ? 8 : 24
        dimensions.frame = NSRect(x: start, y: 6, width: max(0, x - start), height: 16)
    }
}

/// 原生矢量画布，无全局事件监听器；缩放和平移仅使此视图重绘。
final class SVGPreviewCanvas: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private(set) var image: NSImage?
    private(set) var isSyntaxError = false
    private(set) var isFitMode = true
    private(set) var zoomScale: CGFloat = 1
    private(set) var offset = NSPoint.zero
    var backgroundMode: ImageBackgroundMode = .checkerboard { didSet { needsDisplay = true } }
    var isActive = false { didSet { if !isActive { dragStart = nil } } }
    var onFocused: () -> Void = {}
    var onTransformChanged: () -> Void = {}
    private var dragStart: NSPoint?
    private var dragOffset = NSPoint.zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        setAccessibilityRole(.image)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setImage(_ image: NSImage?, invalid: Bool) {
        self.image = image
        isSyntaxError = invalid
        needsDisplay = true
    }
    func toggleFit() {
        isFitMode.toggle()
        if isFitMode { zoomScale = 1; offset = .zero }
        needsDisplay = true
    }
    func resetTransform() {
        isFitMode = true
        zoomScale = 1
        offset = .zero
        needsDisplay = true
        onTransformChanged()
    }
    override func mouseDown(with event: NSEvent) {
        guard isActive else { return }
        window?.makeFirstResponder(self)
        onFocused()
        if event.clickCount == 2 { resetTransform(); dragStart = nil; return }
        dragStart = convert(event.locationInWindow, from: nil)
        dragOffset = offset
    }
    override func mouseDragged(with event: NSEvent) {
        guard isActive, let dragStart else { return }
        let point = convert(event.locationInWindow, from: nil)
        offset = NSPoint(x: dragOffset.x + point.x - dragStart.x, y: dragOffset.y + point.y - dragStart.y)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) { dragStart = nil }
    override func scrollWheel(with event: NSEvent) {
        guard isActive else { return }
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        onFocused()
        zoomScale = min(max(zoomScale * (delta > 0 ? 1.08 : 0.92), 0.1), 10)
        needsDisplay = true
        onTransformChanged()
    }
    var imageFrame: NSRect? {
        guard let image else { return nil }
        let base = image.size
        let factor = isFitMode ? min(max(0, bounds.width - 32) / base.width, max(0, bounds.height - 32) / base.height) : 1
        let size = NSSize(width: base.width * factor * zoomScale, height: base.height * factor * zoomScale)
        return NSRect(x: bounds.midX - size.width / 2 + offset.x, y: bounds.midY - size.height / 2 + offset.y, width: size.width, height: size.height)
    }
    override func draw(_ dirtyRect: NSRect) {
        drawBackground(dirtyRect)
        if let image, let rect = imageFrame {
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
        } else {
            let icon = NSImage(systemSymbolName: "photo.badge.exclamationmark", accessibilityDescription: nil)
            icon?.draw(in: NSRect(x: bounds.midX - 14, y: bounds.midY - 30, width: 28, height: 28), from: .zero, operation: .sourceOver, fraction: 0.45, respectFlipped: true, hints: nil)
            let text = L10n.t("Invalid SVG content") as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY + 6), withAttributes: attributes)
        }
    }
    private func drawBackground(_ dirtyRect: NSRect) {
        switch backgroundMode {
        case .defaultTheme: return
        case .black: NSColor.black.setFill(); dirtyRect.fill()
        case .white: NSColor.white.setFill(); dirtyRect.fill()
        case .checkerboard, .darkCheckerboard:
            let dark = backgroundMode == .darkCheckerboard
            NSColor(white: dark ? 0.22 : 0.94, alpha: 1).setFill()
            dirtyRect.fill()
            let tiles = NSBezierPath()
            let edge: CGFloat = 8
            let rect = dirtyRect.intersection(bounds)
            guard !rect.isEmpty else { return }
            for row in Int(floor(rect.minY / edge))...Int(floor(rect.maxY / edge)) {
                for col in Int(floor(rect.minX / edge))...Int(floor(rect.maxX / edge)) where (row + col) % 2 != 0 {
                    tiles.appendRect(NSRect(x: CGFloat(col) * edge, y: CGFloat(row) * edge, width: edge, height: edge))
                }
            }
            NSColor(white: dark ? 0.14 : 0.82, alpha: 1).setFill()
            tiles.fill()
        }
    }
}
