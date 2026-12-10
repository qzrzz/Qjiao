import AppKit

enum ImageViewportInput {
    case pan(NSSize)
    case zoom(factor: CGFloat, point: NSPoint?)
    case resetPan
}

/// 保存用户变换。滚轮缩放时，鼠标下的原图像素留在同一屏幕坐标。
struct ImageViewportTransform: Equatable {
    var customZoom: CGFloat?
    var offset = NSSize.zero

    mutating func apply(_ input: ImageViewportInput, presetZoom: CGFloat, viewport: NSSize) {
        switch input {
        case .pan(let delta):
            guard delta.width.isFinite, delta.height.isFinite else { return }
            offset.width += delta.width
            offset.height += delta.height
        case .zoom(let factor, let point):
            let current = customZoom ?? presetZoom
            guard current.isFinite, current > 0, factor.isFinite, factor > 0 else { return }
            let next = min(20, max(0.05, current * factor))
            guard abs(next - current) > 0.0001 else { return }
            if let point {
                let x = point.x - viewport.width / 2
                let y = point.y - viewport.height / 2
                let ratio = next / current
                offset = NSSize(width: x - (x - offset.width) * ratio, height: y - (y - offset.height) * ratio)
            }
            customZoom = next
        case .resetPan:
            offset = .zero
        }
    }

    static func input(forScroll event: NSEvent, at point: NSPoint) -> ImageViewportInput? {
        let x = event.deltaX
        let y = event.deltaY
        if event.modifierFlags.contains(.command) {
            return abs(y) > 0.01 ? .pan(NSSize(width: 0, height: y * 10)) : nil
        }
        if event.modifierFlags.contains(.shift) {
            let delta = abs(x) > abs(y) ? x : y
            return abs(delta) > 0.01 ? .pan(NSSize(width: delta * 10, height: 0)) : nil
        }
        return abs(y) > 0.01 ? .zoom(factor: y > 0 ? 1.08 : 0.92, point: point) : nil
    }
}


extension NSView {
    func viewportScrollInput(_ event: NSEvent) -> ImageViewportInput? {
        guard let window, window.attachedSheet == nil, !window.isSheet,
              !isHiddenOrHasHiddenAncestor, NSApp.modalWindow == nil else { return nil }
        return ImageViewportTransform.input(forScroll: event, at: convert(event.locationInWindow, from: nil))
    }
}
