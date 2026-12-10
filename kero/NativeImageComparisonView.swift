import AppKit
import UniformTypeIdentifiers

/// AppKit 负责对比分界、图像入口和本地液态玻璃卡片。
final class NativeImageComparisonView: ImageComparisonDropView {
    struct PhotoInfo {
        let title: String
        let metadata: ImageMetadata
    }

    let before = ComparisonInfoCard(removable: false)
    let after = ComparisonInfoCard(removable: true)
    let divider = ImageComparisonDivider()
    private let placeholder = NSGlassEffectView()
    private let placeholderBody = NSView()
    private let placeholderIcon = NSImageView()
    private let heading = NSTextField(labelWithString: "")
    private let instruction = NSTextField(wrappingLabelWithString: "")
    private let paste = NSButton()
    private let choose = NSButton()
    private var awaitingImage = true
    private var splitOffset: CGFloat = 0
    var onAsset: (ImageComparisonAsset) -> Void = { _ in }
    var onRemove: () -> Void = {}
    var onInput: ((ImageViewportInput) -> Void)?
    var buildViewportMenu: (() -> NSMenu)?
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        placeholder.contentView = placeholderBody
        placeholder.cornerRadius = 9
        if #available(macOS 27, *) { placeholder.effectIsInteractive = true }
        heading.alignment = .center
        heading.font = .systemFont(ofSize: 13)
        instruction.alignment = .center
        instruction.font = .systemFont(ofSize: 11)
        instruction.textColor = .secondaryLabelColor
        for button in [paste, choose] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.target = self
        }
        paste.action = #selector(pasteFromClipboard)
        choose.action = #selector(chooseFile)
        [placeholderIcon, heading, instruction, paste, choose].forEach { placeholderBody.addSubview($0) }
        [before, divider, after, placeholder].forEach { addSubview($0) }
        after.onRemove = { [weak self] in self?.onRemove() }
        divider.onViewportInput = { [weak self] input in self?.onInput?(input) }
        divider.buildViewportMenu = { [weak self] in self?.buildViewportMenu?() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(before: PhotoInfo, after: PhotoInfo?, splitOffset: CGFloat, span: CGFloat, ratio: CGFloat, highlighted: Bool) {
        self.splitOffset = splitOffset
        awaitingImage = after == nil
        self.before.update(before)
        self.after.isHidden = awaitingImage
        if let after { self.after.update(after) }
        placeholder.isHidden = !awaitingImage
        divider.configure(span: span, ratio: ratio)
        placeholderIcon.image = NSImage(systemSymbolName: highlighted ? "square.and.arrow.down.fill" : "photo.badge.plus",
                                       accessibilityDescription: nil)
        placeholderIcon.contentTintColor = highlighted ? .controlAccentColor : .secondaryLabelColor
        heading.stringValue = L10n.t("Compare Image")
        instruction.stringValue = L10n.t("Drop an image file here, or paste from clipboard")
        paste.title = L10n.t("Paste")
        paste.toolTip = L10n.t("Paste image from clipboard")
        choose.title = L10n.t("Choose...")
        choose.toolTip = L10n.t("Select a compare image file")
        needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let target = super.hitTest(point)
        return target === self ? nil : target
    }
    override func scrollWheel(with event: NSEvent) {
        guard let onInput, let input = viewportScrollInput(event) else { return super.scrollWheel(with: event) }
        onInput(input)
    }
    override func menu(for event: NSEvent) -> NSMenu? { buildViewportMenu?() }

    override func layout() {
        super.layout()
        let split = bounds.midX + splitOffset
        divider.frame = NSRect(x: split - 13, y: 0, width: 26, height: bounds.height)
        let cardWidth = max(0, min(245, (bounds.width - 30) / 2))
        before.frame = NSRect(x: 10, y: 10, width: cardWidth, height: 42)
        after.frame = NSRect(x: bounds.width - cardWidth - 10, y: 10, width: cardWidth, height: 42)
        let right = max(0, min(bounds.width, bounds.width - max(0, split)))
        let width = min(310, max(0, right - 20))
        let height = min(132, max(0, bounds.height - 24))
        placeholder.isHidden = !awaitingImage || width < 70 || height < 60
        placeholder.frame = NSRect(x: bounds.maxX - (right + width) / 2,
                                   y: (bounds.height - height) / 2, width: width, height: height)
        placeholderBody.frame = placeholder.bounds
        let compact = width < 170 || height < 122
        heading.isHidden = height < 90
        instruction.isHidden = compact
        placeholderIcon.frame = NSRect(x: (width - 24) / 2, y: height - 34, width: 24, height: 24)
        heading.frame = NSRect(x: 5, y: height - 56, width: max(0, width - 10), height: 17)
        instruction.frame = NSRect(x: 8, y: height - 95, width: max(0, width - 16), height: 34)
        let buttonWidth = min(94, max(0, (width - 14) / 2))
        paste.frame = NSRect(x: (width - 2 * buttonWidth - 4) / 2, y: 7, width: buttonWidth, height: 23)
        choose.frame = NSRect(x: paste.frame.maxX + 4, y: 7, width: buttonWidth, height: 23)
    }

    @objc private func pasteFromClipboard() { dropReceiver?.receive(.general) }

    @objc private func chooseFile() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self, self.window != nil, let url = panel.url,
                  let asset = ImageComparisonAsset(url: url) else { return }
            self.dropReceiver?.cancel()
            self.onAsset(asset)
        }
    }
}

final class ImageComparisonDivider: NSView {
    var onRatio: (CGFloat) -> Void = { _ in }
    var onViewportInput: ((ImageViewportInput) -> Void)?
    var buildViewportMenu: (() -> NSMenu?)?
    private var span: CGFloat = 1
    private var ratio: CGFloat = 0.5
    private var drag: (x: CGFloat, ratio: CGFloat, span: CGFloat)?
    private let symbol = NSImage(systemSymbolName: "arrow.left.and.right", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityRole(.splitter)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(span: CGFloat, ratio: CGFloat) {
        self.span = max(1, span)
        self.ratio = ratio
        setAccessibilityLabel(L10n.t("Compare Mode"))
        needsDisplay = true
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    override func mouseDown(with event: NSEvent) {
        drag = (event.locationInWindow.x, ratio, span)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        onRatio(min(0.95, max(0.05, drag.ratio + (event.locationInWindow.x - drag.x) / drag.span)))
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        drag = nil
    }

    override func scrollWheel(with event: NSEvent) {
        guard let parent = superview, let onViewportInput, let input = parent.viewportScrollInput(event)
        else { return super.scrollWheel(with: event) }
        onViewportInput(input)
    }
    override func menu(for event: NSEvent) -> NSMenu? { buildViewportMenu?() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.9).setFill()
        NSRect(x: bounds.midX - 0.75, y: 0, width: 1.5, height: bounds.height).fill()
        for y in [8, bounds.height - 24] {
            let pill = NSRect(x: bounds.midX - 12, y: y, width: 24, height: 16)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: pill, xRadius: 8, yRadius: 8).fill()
            symbol?.draw(in: pill.insetBy(dx: 6, dy: 3), from: .zero, operation: .sourceOver,
                         fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

final class ComparisonInfoCard: NSGlassEffectView {
    private let body = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let details = NSTextField(labelWithString: "")
    private let remove = NSButton()
    var onRemove: () -> Void = {}

    init(removable: Bool) {
        super.init(frame: .zero)
        cornerRadius = 6
        if #available(macOS 27, *) { effectIsInteractive = removable }
        contentView = body
        for label in [titleLabel, details] {
            label.isSelectable = true
            label.lineBreakMode = .byTruncatingTail
            label.usesSingleLineMode = true
            body.addSubview(label)
        }
        titleLabel.font = .systemFont(ofSize: 11)
        details.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        details.textColor = .secondaryLabelColor
        remove.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        remove.isBordered = false
        remove.target = self
        remove.action = #selector(removeImage)
        remove.isHidden = !removable
        body.addSubview(remove)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ info: NativeImageComparisonView.PhotoInfo) {
        titleLabel.stringValue = info.title
        titleLabel.toolTip = info.title
        let image = info.metadata
        details.stringValue = L10n.format("%@ × %@ px", String(image.pixelWidth), String(image.pixelHeight)) + " • " + image.fileSizeString
        remove.toolTip = L10n.t("Remove comparison image")
        remove.setAccessibilityLabel(remove.toolTip)
    }
    override func layout() {
        super.layout()
        body.frame = bounds
        titleLabel.frame = NSRect(x: 8, y: 22, width: max(0, bounds.width - (remove.isHidden ? 16 : 34)), height: 16)
        details.frame = NSRect(x: 8, y: 5, width: max(0, bounds.width - 16), height: 16)
        remove.frame = NSRect(x: max(0, bounds.width - 24), y: 22, width: 18, height: 16)
    }
    @objc private func removeImage() { onRemove() }
}
