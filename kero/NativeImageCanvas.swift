import AppKit

/// 在同一视口中绘制背景和双图，避免放大后创建超出窗口尺寸的图层或遮罩。
final class NativeImageCanvas: ImageComparisonDropView {
    struct Content {
        let image: NSImage
        var comparison: NSImage?
        let imageSize: NSSize
        let offset: NSSize
        let rotation: Double
        let horizontalFlip: Bool
        let verticalFlip: Bool
        let zoom: CGFloat
        let background: ImageBackgroundMode
        /// 分界线相对视口中心的位置。nil 表示单图模式。
        let splitOffset: CGFloat?

        func matches(_ other: Self) -> Bool {
            image === other.image && comparison === other.comparison &&
            imageSize == other.imageSize && offset == other.offset && rotation == other.rotation &&
            horizontalFlip == other.horizontalFlip && verticalFlip == other.verticalFlip &&
            zoom == other.zoom && background == other.background && splitOffset == other.splitOffset
        }
    }

    override var isFlipped: Bool { true }
    private var content: Content?
    var onInput: ((ImageViewportInput) -> Void)?
    var onFocused: () -> Void = {}
    var buildMenu: (() -> NSMenu)?
    private var lastDragPoint: NSPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? {
        onInput == nil ? nil : super.hitTest(point)
    }

    override func menu(for event: NSEvent) -> NSMenu? { buildMenu?() }

    override func mouseDown(with event: NSEvent) {
        guard acceptsViewportInput else { return }
        onFocused()
        if event.clickCount == 2 {
            lastDragPoint = nil
            onInput?(.resetPan)
        } else {
            lastDragPoint = convert(event.locationInWindow, from: nil)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let lastDragPoint, acceptsViewportInput else { return }
        let point = convert(event.locationInWindow, from: nil)
        self.lastDragPoint = point
        onInput?(.pan(NSSize(width: point.x - lastDragPoint.x, height: point.y - lastDragPoint.y)))
    }

    override func mouseUp(with event: NSEvent) { lastDragPoint = nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        lastDragPoint = nil
    }

    override func scrollWheel(with event: NSEvent) {
        guard let onInput, let input = viewportScrollInput(event)
        else { return super.scrollWheel(with: event) }
        onInput(input)
    }

    override func magnify(with event: NSEvent) {
        guard acceptsViewportInput, event.magnification != 0, let onInput else { return super.magnify(with: event) }
        onInput(.zoom(factor: 1 + event.magnification, point: nil))
    }

    private var acceptsViewportInput: Bool {
        guard let window, window.attachedSheet == nil, !window.isSheet, !isHiddenOrHasHiddenAncestor else { return false }
        return NSApp.modalWindow == nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        let resized = frame.size != newSize
        super.setFrameSize(newSize)
        if resized { needsDisplay = true }
    }

    func update(_ content: Content) {
        guard self.content?.matches(content) != true else { return }
        self.content = content
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let content else { return }
        drawBackground(content.background, in: dirtyRect)
        guard !content.imageSize.width.isZero, !content.imageSize.height.isZero else { return }
        if let split = content.splitOffset {
            let x = min(bounds.maxX, max(bounds.minX, bounds.midX + split))
            let left = NSRect(x: bounds.minX, y: bounds.minY, width: x - bounds.minX, height: bounds.height)
            let right = NSRect(x: x, y: bounds.minY, width: bounds.maxX - x, height: bounds.height)
            if left.intersects(dirtyRect) { drawImage(content.image, content: content, clip: left) }
            if let comparison = content.comparison, right.intersects(dirtyRect) {
                drawImage(comparison, content: content, clip: right)
            }
        } else {
            drawImage(content.image, content: content, clip: bounds)
        }
    }

    private func drawImage(_ image: NSImage, content: Content, clip: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: clip).addClip()
        if content.background == .defaultTheme {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.1)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.set()
        }

        let transform = NSAffineTransform()
        transform.translateX(by: bounds.midX + content.offset.width, yBy: bounds.midY + content.offset.height)
        transform.rotate(byDegrees: content.rotation)
        transform.scaleX(by: content.horizontalFlip ? -1 : 1, yBy: content.verticalFlip ? -1 : 1)
        transform.concat()
        let size = content.imageSize
        let target = NSRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        let interpolation: NSImageInterpolation = content.zoom > 1.0001 ? .none : .high
        NSGraphicsContext.current?.shouldAntialias = interpolation != .none
        image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1,
                   respectFlipped: true, hints: [.interpolation: interpolation])
    }

    private func drawBackground(_ background: ImageBackgroundMode, in dirtyRect: NSRect) {
        switch background {
        case .defaultTheme: return
        case .black: NSColor.black.setFill(); dirtyRect.fill()
        case .white: NSColor.white.setFill(); dirtyRect.fill()
        case .checkerboard, .darkCheckerboard:
            let dark = background == .darkCheckerboard
            NSColor(white: dark ? 0.24 : 0.92, alpha: 1).setFill()
            dirtyRect.fill()
            let visible = dirtyRect.intersection(bounds)
            guard !visible.isEmpty else { return }
            let edge: CGFloat = 8
            let tiles = NSBezierPath()
            let rows = Int(floor(visible.minY / edge))..<Int(ceil(visible.maxY / edge))
            let columns = Int(floor(visible.minX / edge))..<Int(ceil(visible.maxX / edge))
            for row in rows {
                for column in columns where (row + column) % 2 != 0 {
                    tiles.appendRect(NSRect(x: CGFloat(column) * edge, y: CGFloat(row) * edge,
                                            width: edge, height: edge))
                }
            }
            NSColor(white: dark ? 0.12 : 0.78, alpha: 1).setFill()
            tiles.fill()
        }
    }
}
