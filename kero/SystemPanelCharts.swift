import AppKit
import QuartzCore

/// 固定容量的小图只在数据或配色变化时重绘，不创建 SwiftUI Canvas 图形树。
final class SystemSparklineView: NSView {
    override var isFlipped: Bool { true }
    private var values: [Double] = []
    private var capacity = 60
    private var tint = NSColor.controlAccentColor
    func configure(values: [Double], capacity: Int, tint: NSColor) {
        guard self.values != values || self.capacity != capacity || self.tint != tint else { return }
        self.values = values
        self.capacity = capacity
        self.tint = tint
        needsDisplay = true
    }
    static func points(values: [Double], capacity: Int, in plot: CGRect) -> [CGPoint] {
        let samples = Array(values.suffix(max(1, capacity)))
        guard !samples.isEmpty else { return [] }
        let step = samples.count > 1 ? plot.width / CGFloat(samples.count - 1) : 0
        return samples.enumerated().map { index, value in
            let clamped = value.isFinite ? min(1, max(0, value)) : 0
            let x = samples.count == 1 ? plot.maxX : plot.minX + CGFloat(index) * step
            let y = plot.minY + 1.5 + max(1, plot.height - 3) * (1 - CGFloat(clamped))
            return CGPoint(x: x, y: y)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let plot = bounds.insetBy(dx: 1, dy: 1)
        let points = Self.points(values: values, capacity: capacity, in: plot)
        if points.count >= 2 {
            let area = NSBezierPath()
            area.move(to: NSPoint(x: points[0].x, y: plot.maxY))
            for point in points { area.line(to: point) }
            area.line(to: NSPoint(x: points.last!.x, y: plot.maxY))
            area.close()
            NSGraphicsContext.saveGraphicsState()
            area.addClip()
            NSGradient(starting: tint.withAlphaComponent(0.22), ending: tint.withAlphaComponent(0.02))?.draw(from: NSPoint(x: plot.midX, y: plot.minY), to: NSPoint(x: plot.midX, y: plot.maxY), options: [])
            NSGraphicsContext.restoreGraphicsState()
            let line = NSBezierPath()
            line.move(to: points[0])
            for point in points.dropFirst() { line.line(to: point) }
            line.lineWidth = 1.25
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            tint.setStroke()
            line.stroke()
        } else if let point = points.first {
            tint.setFill()
            NSBezierPath(ovalIn: NSRect(x: point.x - 1.25, y: point.y - 1.25, width: 2.5, height: 2.5)).fill()
        }
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).stroke()
    }
}

final class SystemRingView: NSView {
    private let track = CAShapeLayer()
    private let fill = CAShapeLayer()
    private var lastProgress: Double = 0
    private var lastHasValue = false
    private var lastTint: NSColor = .controlAccentColor
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        for shape in [track, fill] {
            shape.fillColor = nil
            shape.lineWidth = 1.5
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        fill.strokeEnd = 0
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }
    func configure(progress: Double, hasValue: Bool, tint: NSColor) {
        lastProgress = progress
        lastHasValue = hasValue
        lastTint = tint
        let next = hasValue && progress.isFinite ? CGFloat(min(1, max(0, progress))) : 0
        let previous = fill.presentation()?.strokeEnd ?? fill.strokeEnd
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.strokeEnd = next
        applyColors()
        CATransaction.commit()
        if window != nil, previous != next, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let animation = CABasicAnimation(keyPath: "strokeEnd")
            animation.fromValue = previous
            animation.toValue = next
            animation.duration = 0.25
            fill.add(animation, forKey: "progress")
        }
    }
    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.strokeColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
            fill.strokeColor = (lastHasValue ? lastTint : NSColor.labelColor.withAlphaComponent(0.18)).cgColor
        }
    }
    override func layout() {
        super.layout()
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: max(0, min(rect.width, rect.height) / 2), startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = bounds
        fill.frame = bounds
        track.path = path
        fill.path = path
        CATransaction.commit()
    }
}

final class SystemReachabilityBarsView: NSView {
    private var history: [ReachabilitySample] = []
    func configure(_ history: [ReachabilitySample]) {
        guard self.history != history else { return }
        self.history = history
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let plot = bounds.insetBy(dx: 2, dy: 2)
        let samples = Array(history.suffix(ReachabilityBarMetrics.historyCapacity))
        let count = max(samples.count, 1)
        let width = min(4, max(1, (plot.width - CGFloat(count - 1)) / CGFloat(count)))
        var x = plot.maxX - CGFloat(count) * width - CGFloat(count - 1)
        if samples.isEmpty {
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: plot.minY, width: width, height: max(1, plot.height * 0.2)), xRadius: 1, yRadius: 1).fill()
        } else {
            for sample in samples {
                let fraction = ReachabilityBarMetrics.barHeight(for: sample)
                let color: NSColor = !sample.ok ? .init(srgbRed: 0.9, green: 0.35, blue: 0.3, alpha: 1) : (fraction > 0.45 ? .init(srgbRed: 167.0 / 255, green: 201.0 / 255, blue: 0, alpha: 1) : .init(srgbRed: 0.25, green: 0.73, blue: 0.31, alpha: 1))
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: plot.minY, width: width, height: max(1, plot.height * fraction)), xRadius: 1, yRadius: 1).fill()
                x += width + 1
            }
        }
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).stroke()
    }
}
