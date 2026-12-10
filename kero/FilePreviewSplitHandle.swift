import AppKit

/// 拖动只改原生 frame，松手才写回共享偏好；双击恢复等分。
final class FilePreviewSplitHandle: NSView {
    var isSideBySide = false
    var availableLength: CGFloat = 0
    var fraction: CGFloat = 0.5
    var onChange: (CGFloat, Bool) -> Void = { _, _ in }
    var onFocused: () -> Void = {}
    var isDragging: Bool { startPosition != nil }
    private var startPosition: CGFloat?
    private var startFraction: CGFloat = 0.5
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel(L10n.t("Resize Pane"))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func resetCursorRects() { addCursorRect(bounds, cursor: isSideBySide ? .resizeLeftRight : .resizeUpDown) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        if isSideBySide {
            NSRect(x: bounds.midX, y: 0, width: 1, height: bounds.height).fill()
        } else {
            NSRect(x: 0, y: bounds.midY, width: bounds.width, height: 1).fill()
        }
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onFocused()
        if event.clickCount == 2 { onChange(0.5, true); startPosition = nil; return }
        startPosition = superview.map { coordinate($0.convert(event.locationInWindow, from: nil)) }
        startFraction = fraction
    }
    override func mouseDragged(with event: NSEvent) {
        guard let startPosition, let parent = superview, availableLength > 0 else { return }
        let position = coordinate(parent.convert(event.locationInWindow, from: nil))
        onChange(clamp(startFraction + (position - startPosition) / availableLength), false)
    }
    override func mouseUp(with event: NSEvent) {
        guard startPosition != nil else { return }
        mouseDragged(with: event)
        startPosition = nil
        onChange(fraction, true)
    }
    private func coordinate(_ point: NSPoint) -> CGFloat { isSideBySide ? point.x : point.y }

    private func clamp(_ value: CGFloat) -> CGFloat {
        let minimum: CGFloat = isSideBySide ? 0.2 : 0.15
        return min(max(value, minimum), 1 - minimum)
    }

    override func keyDown(with event: NSEvent) {
        let forward: UInt16 = isSideBySide ? 124 : 125
        let backward: UInt16 = isSideBySide ? 123 : 126
        if event.keyCode == forward { onChange(clamp(fraction + 0.05), true) }
        else if event.keyCode == backward { onChange(clamp(fraction - 0.05), true) }
        else { super.keyDown(with: event) }
    }
}
