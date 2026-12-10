import AppKit

/// 根据图像 1 物理像素在 View 中的实际 Point 比例 (pixelScale = unrotatedWidth / pixelWidth) 计算主刻度步长 (px)
/// 目标：主刻度在屏幕上约 60pt 间距，自动进位到 1/2/5 × 10^n
func calculateRulerStep(pixelScale: CGFloat) -> CGFloat {
    let targetPointStep: CGFloat = 60.0
    let rawPxStep = targetPointStep / max(pixelScale, 0.0001)

    let exponent = floor(log10(rawPxStep))
    let base = pow(10.0, exponent)
    let fraction = rawPxStep / base

    let stepFactor: CGFloat
    if fraction <= 1.5 {
        stepFactor = 1
    } else if fraction <= 3.5 {
        stepFactor = 2
    } else if fraction <= 7.5 {
        stepFactor = 5
    } else {
        stepFactor = 10
    }

    return base * stepFactor
}

/// 标尺在原始图像坐标系中计算刻度，沿当前视口只绘制可见的部分。
final class NativeImageRuler: NSView {
    enum Axis { case horizontal, vertical }
    struct Tick: Equatable {
        let position: CGFloat
        let length: CGFloat
        let label: Int?
    }

    let axis: Axis
    private let indicator = RulerIndicator()
    var onDoubleClick: (NSPoint) -> Void = { _ in }
    var onGuideDrag: (NSPoint) -> Void = { _ in }
    var onGuideEnd: (NSPoint) -> Void = { _ in }
    private var dragStart: NSPoint?
    private var draggingGuide = false
    private let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
    private var origin: CGFloat = 0
    private var scale: CGFloat = 1
    private var pointer: CGFloat?
    private let corner: CGFloat = 20
    var onViewportInput: ((ImageViewportInput) -> Void)?
    var buildViewportMenu: (() -> NSMenu)?

    override func scrollWheel(with event: NSEvent) {
        guard let onViewportInput, let input = viewportScrollInput(event) else { return super.scrollWheel(with: event) }
        onViewportInput(input)
    }

    override func magnify(with event: NSEvent) {
        guard let onViewportInput, window?.attachedSheet == nil, NSApp.modalWindow == nil,
              event.magnification != 0 else { return super.magnify(with: event) }
        onViewportInput(.zoom(factor: 1 + event.magnification, point: nil))
    }

    override func menu(for event: NSEvent) -> NSMenu? { buildViewportMenu?() }

    override var isFlipped: Bool { true }

    init(axis: Axis) {
        self.axis = axis
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityElement(false)
        indicator.wantsLayer = true
        indicator.isHidden = true
        addSubview(indicator)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        draggingGuide = false
        if event.clickCount == 2 {
            dragStart = nil
            onDoubleClick(point)
        } else {
            dragStart = point
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard draggingGuide || hypot(point.x - dragStart.x, point.y - dragStart.y) >= 2 else { return }
        draggingGuide = true
        onGuideDrag(point)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragStart = nil
            draggingGuide = false
        }
        if draggingGuide { onGuideEnd(convert(event.locationInWindow, from: nil)) }
    }

    func update(origin: CGFloat, scale: CGFloat, pointer: CGFloat?) {
        if self.origin != origin || self.scale != scale {
            self.origin = origin
            self.scale = scale
            needsDisplay = true
        }
        updatePointer(pointer)
    }

    func updatePointer(_ pointer: CGFloat?) {
        guard self.pointer != pointer else { return }
        self.pointer = pointer
        updateIndicator()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let resized = frame.size != newSize
        super.setFrameSize(newSize)
        if resized {
            needsDisplay = true
            updateIndicator()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        updateIndicator()
    }

    private func updateIndicator() {
        let span = axis == .horizontal ? bounds.width : bounds.height
        guard let pointer, pointer.isFinite, pointer >= corner, pointer < span else {
            indicator.isHidden = true
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            indicator.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }
        indicator.frame = axis == .horizontal
            ? NSRect(x: pointer - 0.5, y: 0, width: 1, height: bounds.height)
            : NSRect(x: 0, y: pointer - 0.5, width: bounds.width, height: 1)
        indicator.isHidden = false
    }

    static func ticks(origin: CGFloat, scale: CGFloat, visible: ClosedRange<CGFloat>) -> [Tick] {
        guard origin.isFinite, scale.isFinite, scale > 0.0001 else { return [] }
        let subdivisions = 10
        let pixelStep = calculateRulerStep(pixelScale: scale) / CGFloat(subdivisions)
        let step = pixelStep * scale
        guard step.isFinite, step > 0,
              let first = Int(exactly: ceil((visible.lowerBound - origin) / step)),
              let last = Int(exactly: floor((visible.upperBound - origin) / step)),
              first <= last else { return [] }
        return (first...last).map { index in
            let marker = index % subdivisions
            let major = marker == 0
            return Tick(position: origin + CGFloat(index) * step,
                        length: major ? 6 : (abs(marker) == subdivisions / 2 ? 4 : 2.5),
                        label: major ? Int(exactly: (CGFloat(index) * pixelStep).rounded()) : nil)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        let horizontal = axis == .horizontal
        let length = horizontal ? bounds.width : bounds.height
        let depth = horizontal ? bounds.height : bounds.width
        NSColor.labelColor.withAlphaComponent(0.15).setFill()
        (horizontal
            ? NSRect(x: 0, y: max(0, depth - 1), width: length, height: 1)
            : NSRect(x: max(0, depth - 1), y: 0, width: 1, height: length)).fill()
        guard length >= corner else { return }
        for tick in Self.ticks(origin: origin, scale: scale, visible: corner...length) {
            NSColor.labelColor.withAlphaComponent(tick.length == 6 ? 0.55 : (tick.length == 4 ? 0.35 : 0.20)).setFill()
            (horizontal
                ? NSRect(x: tick.position - 0.5, y: depth - tick.length, width: 1, height: tick.length)
                : NSRect(x: depth - tick.length, y: tick.position - 0.5, width: tick.length, height: 1)).fill()
            if let label = tick.label { drawLabel(label, at: tick.position, horizontal: horizontal) }
        }
    }

    private func drawLabel(_ value: Int, at position: CGFloat, horizontal: Bool) {
        let text = String(value) as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor.secondaryLabelColor]
        let size = text.size(withAttributes: attributes)
        if horizontal {
            text.draw(at: NSPoint(x: position - size.width / 2, y: 6 - size.height / 2), withAttributes: attributes)
        } else {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let transform = NSAffineTransform()
            transform.translateX(by: 6, yBy: position)
            transform.rotate(byDegrees: -90)
            transform.concat()
            text.draw(at: NSPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: attributes)
        }
    }
}


private final class RulerIndicator: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
