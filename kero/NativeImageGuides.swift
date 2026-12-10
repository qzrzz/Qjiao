import AppKit

/// 参考线相对原始图像的方向。
enum GuideOrientation: String, CaseIterable, Identifiable, Codable {
    case horizontal = "Horizontal"
    case vertical = "Vertical"

    var id: String { rawValue }
}

/// 参考线模型，保存像素物理坐标 (相对于图像原点 0,0)
struct GuideLine: Identifiable, Equatable, Hashable {
    let id: UUID
    var orientation: GuideOrientation
    /// 图像真实像素坐标 (px)
    var pixelPosition: CGFloat

    init(id: UUID = UUID(), orientation: GuideOrientation, pixelPosition: CGFloat) {
        self.id = id
        self.orientation = orientation
        self.pixelPosition = pixelPosition
    }
}

struct ImageGuideDraft: Equatable {
    let orientation: GuideOrientation
    let position: CGFloat
}

struct ImageGuideGeometry: Equatable {
    let origin: NSPoint
    let scale: CGFloat
    let pixels: NSSize
    let rulerInset: CGFloat

    func screenPosition(_ pixel: CGFloat, orientation: GuideOrientation) -> CGFloat {
        (orientation == .horizontal ? origin.y : origin.x) + pixel * scale
    }

    func snap(screenPosition: CGFloat, orientation: GuideOrientation) -> (position: CGFloat, label: String?)? {
        guard scale.isFinite, scale > 0, screenPosition.isFinite else { return nil }
        let axisOrigin = orientation == .horizontal ? origin.y : origin.x
        let pixel = (screenPosition - axisOrigin) / scale
        guard pixel.isFinite else { return nil }
        let extent = orientation == .horizontal ? pixels.height : pixels.width
        let targets: [(CGFloat, String)] = [
            (0, orientation == .horizontal ? "Top Edge" : "Left Edge"),
            (extent / 2, "Center"),
            (extent, orientation == .horizontal ? "Bottom Edge" : "Right Edge"),
        ]
        for (target, label) in targets where abs(pixel - target) * scale <= 7 {
            return (target, L10n.t(label))
        }
        return (pixel, nil)
    }
}

/// 在同一 AppKit 视图内命中、绘制和拖动参考线。拖动期间不发布 SwiftUI 模型。
final class NativeImageGuides: NSView {
    private var geometry = ImageGuideGeometry(origin: .zero, scale: 1, pixels: .zero, rulerInset: 0)
    private var guides: [GuideLine] = []
    private var draft: ImageGuideDraft?
    private var pointer: NSPoint?
    private var locked = false
    private var hoveredID: UUID?
    private var drag: Drag?
    var onChange: ([GuideLine]) -> Void = { _ in }

    private struct Drag {
        let id: UUID
        var position: CGFloat
        var point: NSPoint
        var moved = false
    }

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

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(geometry: ImageGuideGeometry, guides: [GuideLine], draft: ImageGuideDraft?, locked: Bool, pointer: NSPoint?) {
        let redraw = self.geometry != geometry || self.guides != guides || self.draft != draft
        self.geometry = geometry
        self.guides = guides
        self.draft = draft
        self.locked = locked
        let cancelled = drag.map { active in locked || !guides.contains(where: { $0.id == active.id }) } ?? false
        if cancelled { drag = nil }
        if redraw || cancelled { needsDisplay = true }
        updatePointer(pointer)
    }

    func updatePointer(_ point: NSPoint?) {
        let pointerChanged = pointer != point
        pointer = point
        let hover = point.flatMap { guide(at: $0)?.id }
        if hoveredID != hover || (pointerChanged && (draft != nil || hover != nil)) {
            needsDisplay = true
        }
        hoveredID = hover
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !locked, !isHiddenOrHasHiddenAncestor else { return nil }
        let local = convert(point, from: superview)
        return guide(at: local) == nil ? nil : self
    }

    private func guide(at point: NSPoint) -> GuideLine? {
        guard bounds.contains(point), point.x >= geometry.rulerInset, point.y >= geometry.rulerInset else { return nil }
        return guides.reversed().first {
            abs(axisCoordinate(point, orientation: $0.orientation) -
                geometry.screenPosition($0.pixelPosition, orientation: $0.orientation)) < 10
        }
    }

    private func axisCoordinate(_ point: NSPoint, orientation: GuideOrientation) -> CGFloat {
        orientation == .horizontal ? point.y : point.x
    }

    private func shouldRemove(at point: NSPoint, orientation: GuideOrientation) -> Bool {
        let coordinate = axisCoordinate(point, orientation: orientation)
        let maximum = orientation == .horizontal ? bounds.maxY : bounds.maxX
        return coordinate <= geometry.rulerInset || coordinate >= maximum
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard !locked, let line = guide(at: point) else { return }
        drag = Drag(id: line.id, position: line.pixelPosition, point: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var drag, !locked, let line = guides.first(where: { $0.id == drag.id }) else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard drag.moved || hypot(point.x - drag.point.x, point.y - drag.point.y) >= 1 else { return }
        guard let snap = geometry.snap(screenPosition: axisCoordinate(point, orientation: line.orientation),
                                       orientation: line.orientation) else { return }
        drag.moved = true
        drag.position = snap.position
        drag.point = point
        self.drag = drag
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard drag?.moved == true else { drag = nil; return }
        mouseDragged(with: event)
        guard let drag, let index = guides.firstIndex(where: { $0.id == drag.id }) else { return }
        self.drag = nil
        let line = guides[index]
        if shouldRemove(at: drag.point, orientation: line.orientation) {
            guides.remove(at: index)
        } else {
            guides[index].pixelPosition = drag.position
        }
        hoveredID = guide(at: drag.point)?.id
        needsDisplay = true
        onChange(guides)
    }

    override func draw(_ dirtyRect: NSRect) {
        for line in guides {
            let active = drag.flatMap { $0.id == line.id && $0.moved ? $0 : nil }
            drawGuide(orientation: line.orientation, pixel: active?.position ?? line.pixelPosition,
                      point: active?.point ?? pointer, emphasized: active != nil || hoveredID == line.id,
                      removing: active.map { shouldRemove(at: $0.point, orientation: line.orientation) } ?? false)
        }
        if let draft {
            drawGuide(orientation: draft.orientation, pixel: draft.position, point: pointer, emphasized: true, removing: false)
        }
    }

    private func drawGuide(orientation: GuideOrientation, pixel: CGFloat, point: NSPoint?,
                           emphasized: Bool, removing: Bool) {
        let coordinate = geometry.screenPosition(pixel, orientation: orientation)
        guard coordinate.isFinite else { return }
        let horizontal = orientation == .horizontal
        let limit = horizontal ? bounds.maxY : bounds.maxX
        guard coordinate >= -20, coordinate <= limit + 20 else { return }
        let label = geometry.snap(screenPosition: coordinate, orientation: orientation)?.label
        let accent = NSColor.controlAccentColor
        let color = removing ? NSColor.systemRed
            : (label != nil ? .systemYellow : (emphasized ? accent : .systemCyan.withAlphaComponent(0.85)))
        color.setFill()
        let lineRect = horizontal
            ? NSRect(x: 0, y: coordinate - 0.5, width: bounds.width, height: 1)
            : NSRect(x: coordinate - 0.5, y: 0, width: 1, height: bounds.height)
        lineRect.fill()

        guard emphasized else { return }
        let value = L10n.format(horizontal ? "Y: %@ px" : "X: %@ px", String(format: "%.0f", pixel))
        let text = removing ? L10n.t("Release to Delete") : (label.map { value + " • " + $0 } ?? value)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium), .foregroundColor: NSColor.white,
        ]
        let string = text as NSString
        let size = string.size(withAttributes: attributes)
        let bubbleSize = NSSize(width: size.width + 12, height: size.height + 6)
        let x = horizontal ? max(30, (point?.x ?? 50) + 10) : coordinate + 12
        let y = horizontal ? coordinate - bubbleSize.height - 4 : max(30, (point?.y ?? 50) + 10)
        let rect = NSRect(x: min(max(0, bounds.width - bubbleSize.width), max(0, x)),
                          y: min(max(0, bounds.height - bubbleSize.height), max(0, y)),
                          width: bubbleSize.width, height: bubbleSize.height)
        (removing ? NSColor.systemRed : (label != nil ? .systemOrange : accent)).setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        string.draw(at: NSPoint(x: rect.minX + 6, y: rect.minY + 3), withAttributes: attributes)
    }
}
