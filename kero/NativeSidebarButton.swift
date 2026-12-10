import AppKit

class NativeSidebarButton: NSButton {
    var onInvoke: () -> Void = {}
    var onMenu: () -> NSMenu? = { nil }
    var isDropTarget = false { didSet { refreshFill() } }
    private var textToggleIsActive = false
    private var hover = false
    private var tracking: NSTrackingArea?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        isBordered = false
        font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        focusRingType = .none
        target = self
        action = #selector(invoke)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ symbol: String, label: String, active: Bool = false, text: String = "") {
        image = symbol.isEmpty ? nil : NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        title = text
        imagePosition = symbol.isEmpty ? .noImage : text.isEmpty ? .imageOnly : .imageLeading
        textToggleIsActive = symbol.isEmpty && active
        contentTintColor = active ? Theme.cursor : Theme.secondaryForeground
        toolTip = label
        setAccessibilityLabel(label)
        refreshFill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hover = true; refreshFill() }
    override func mouseExited(with event: NSEvent) { hover = false; refreshFill() }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu() }
    private func refreshFill() {
        let color = isDropTarget || textToggleIsActive ? Theme.cursor.withAlphaComponent(0.2) : NSColor.labelColor.withAlphaComponent(hover ? 0.07 : 0)
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = color.cgColor }
    }
    @objc private func invoke() { onInvoke() }
}

final class NativeIconTitleButton: NativeSidebarButton {
    private let icon = NSImageView()
    private let caption = NSTextField(labelWithString: "")
    private var captionSize = NSSize.zero

    private var badgeText = ""
    private var isChipActive = false
    var usesCustomForegroundTint = false
    private let badgeView = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private var badgeSize = NSSize.zero

    private static let iconSide: CGFloat = 14
    private static let iconTitleSpacing: CGFloat = 4
    private static let horizontalPaddingWithTitle: CGFloat = 7

    private var iconWidth: CGFloat { icon.image == nil ? 0 : Self.iconSide }
    private var captionSpacing: CGFloat { iconWidth > 0 && captionSize.width > 0 ? Self.iconTitleSpacing : 0 }
    private var badgeSpacing: CGFloat { (iconWidth > 0 || captionSize.width > 0) && badgeSize.width > 0 ? Self.iconTitleSpacing : 0 }
    private var horizontalPadding: CGFloat {
        (captionSize.width > 0 || badgeSize.width > 0) ? Self.horizontalPaddingWithTitle : 0
    }
    var preferredWidth: CGFloat {
        iconWidth + captionSpacing + captionSize.width + badgeSpacing + badgeSize.width + 2 * horizontalPadding
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.imageScaling = .scaleProportionallyDown
        caption.usesSingleLineMode = true
        caption.lineBreakMode = .byTruncatingTail
        badgeView.wantsLayer = true
        badgeView.layer?.cornerRadius = 7.5
        badgeView.layer?.borderWidth = 0.5
        badgeView.isHidden = true
        badgeLabel.usesSingleLineMode = true
        badgeLabel.alignment = .center
        badgeLabel.font = Self.makeBadgeFont()
        icon.setAccessibilityElement(false)
        caption.setAccessibilityElement(false)
        badgeLabel.setAccessibilityElement(false)
        badgeView.addSubview(badgeLabel)
        addSubview(icon)
        addSubview(caption)
        addSubview(badgeView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func makeBadgeFont() -> NSFont {
        let base = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        if let desc = base.fontDescriptor.withDesign(.rounded),
           let rounded = NSFont(descriptor: desc, size: 10) {
            return rounded
        }
        return base
    }

    override var contentTintColor: NSColor? {
        didSet {
            icon.contentTintColor = contentTintColor
            caption.textColor = contentTintColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshChipColors()
    }

    override func configure(_ symbol: String, label: String, active: Bool = false, text: String = "") {
        configure(symbol, label: label, active: active, text: text, badge: "")
    }

    func configure(_ symbol: String, label: String, active: Bool = false, text: String = "", badge: String = "") {
        isChipActive = active
        badgeText = badge
        super.configure(symbol, label: label, active: active, text: text)
        icon.image = image
        caption.stringValue = text
        caption.font = font
        // NSTextField's intrinsic width omits the drawing insets used by its cell.
        let cellSize = caption.cell?.cellSize ?? caption.intrinsicContentSize
        captionSize = text.isEmpty ? .zero : NSSize(width: ceil(cellSize.width), height: ceil(cellSize.height))

        if badge.isEmpty {
            badgeView.isHidden = true
            badgeLabel.stringValue = ""
            badgeSize = .zero
        } else {
            badgeView.isHidden = false
            badgeLabel.stringValue = badge
            let labelWidth = ceil((badge as NSString).size(withAttributes: [.font: badgeLabel.font ?? Self.makeBadgeFont()]).width)
            badgeSize = NSSize(width: max(16, labelWidth + 8), height: 15)
        }
        refreshChipColors()
        needsLayout = true
    }

    private func refreshChipColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if !usesCustomForegroundTint {
                // 与原 SwiftUI SidebarTabChip 一致：选中项使用主前景色（.primary），次要项用 .secondary。
                let fg: NSColor = isChipActive ? .labelColor : .secondaryLabelColor
                contentTintColor = fg
            }
            if !badgeView.isHidden {
                badgeLabel.textColor = isChipActive ? .labelColor : NSColor.labelColor.withAlphaComponent(0.85)
                badgeView.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isChipActive ? 0.14 : 0.09).cgColor
                badgeView.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            }
        }
    }

    // The button retains its action and accessibility while its subviews draw the content.
    override func draw(_ dirtyRect: NSRect) {}

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func layout() {
        super.layout()
        let reserved = iconWidth + badgeSpacing + badgeSize.width + 2 * horizontalPadding
        let captionWidth = min(captionSize.width, max(0, bounds.width - reserved - (captionSize.width > 0 && iconWidth > 0 ? Self.iconTitleSpacing : 0)))
        let effCaptionSpacing = (iconWidth > 0 && captionWidth > 0) ? Self.iconTitleSpacing : 0
        let contentWidth = iconWidth + effCaptionSpacing + captionWidth + badgeSpacing + badgeSize.width
        var x = bounds.midX - contentWidth / 2
        if iconWidth > 0 {
            icon.frame = NSRect(x: x, y: bounds.midY - iconWidth / 2, width: iconWidth, height: iconWidth)
            x += iconWidth + effCaptionSpacing
        }
        if captionWidth > 0 {
            caption.frame = NSRect(x: x, y: bounds.midY - captionSize.height / 2, width: captionWidth, height: captionSize.height)
            x += captionWidth
        } else {
            caption.frame = .zero
        }
        if badgeSize.width > 0 {
            x += badgeSpacing
            badgeView.frame = NSRect(x: x, y: bounds.midY - badgeSize.height / 2, width: badgeSize.width, height: badgeSize.height)
            let bTextH = ceil((badgeLabel.cell?.cellSize ?? badgeLabel.intrinsicContentSize).height)
            badgeLabel.frame = NSRect(x: 0, y: (badgeSize.height - bTextH) / 2, width: badgeSize.width, height: bTextH)
        }
    }
}
