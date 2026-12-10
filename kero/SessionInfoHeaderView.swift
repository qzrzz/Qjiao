import AppKit

final class SessionInfoHeaderView: NSView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")
    private let refresh = InfoTrackedButton()
    private let reveal = InfoTrackedButton()
    private let copy = InfoTrackedButton()
    private let spinner = NSProgressIndicator()
    private let running = NSProgressIndicator()
    private var busy = false
    private var commandRunning = false
    override var isFlipped: Bool { true }
    // 测量与布局共用同一组行高，放大字体后也不会把路径挤出标题区。
    private var metrics: (title: CGFloat, caption: CGFloat, top: CGFloat) {
        let titleFont = title.font ?? .systemFont(ofSize: SidebarTypography.bodySize)
        let captionFont = subtitle.font ?? .systemFont(ofSize: SidebarTypography.captionSize)
        let titleHeight = ceil(titleFont.ascender - titleFont.descender)
        let captionHeight = max(18, ceil(captionFont.ascender - captionFont.descender))
        return (titleHeight, captionHeight, max(24, titleHeight + (subtitle.isHidden ? 0 : captionHeight + 1)))
    }
    var preferredHeight: CGFloat { 16 + metrics.top + 6 + metrics.caption }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for label in [title, subtitle, path] { label.usesSingleLineMode = true; label.lineBreakMode = .byTruncatingTail }
        path.isSelectable = true
        path.lineBreakMode = .byTruncatingHead
        for progress in [spinner, running] { progress.style = .spinning; progress.controlSize = .mini; progress.isDisplayedWhenStopped = false }
        refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        reveal.image = NSImage(systemSymbolName: "finder", accessibilityDescription: nil)
        copy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        for child in [icon, title, subtitle, path, refresh, reveal, copy, spinner, running] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ content: SessionInfoContent) {
        let data = content.header
        title.stringValue = data.title
        subtitle.stringValue = data.subtitle ?? ""
        subtitle.isHidden = data.subtitle == nil
        if path.stringValue != data.displayedPath { path.stringValue = data.displayedPath }
        path.toolTip = data.path
        path.setAccessibilityLabel(L10n.format("Current directory: %@", data.path))
        title.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .semibold)
        title.textColor = Theme.foreground
        for field in [subtitle, path] { field.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular); field.textColor = Theme.secondaryForeground }
        refresh.toolTip = L10n.t(data.busy ? "Refreshing…" : "Refresh")
        refresh.setAccessibilityLabel(refresh.toolTip)
        reveal.toolTip = L10n.t("Open in Finder")
        reveal.setAccessibilityLabel(reveal.toolTip)
        copy.toolTip = L10n.t("Copy Path")
        copy.setAccessibilityLabel(copy.toolTip)
        refresh.onInvoke = content.refresh
        reveal.onInvoke = content.revealPath
        copy.onInvoke = content.copyPath
        reveal.isEnabled = !data.path.isEmpty
        copy.isEnabled = !data.path.isEmpty
        busy = data.busy
        configureIcon(image: data.icon, running: data.running)
        updateBusy()
        needsLayout = true
    }
    func configureIcon(image: NSImage?, running: Bool) {
        icon.image = image ?? NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)
        icon.contentTintColor = Theme.cursor
        commandRunning = image == nil && running
        updateBusy()
    }
    private func updateBusy() {
        refresh.isHidden = busy
        spinner.isHidden = !busy
        icon.isHidden = commandRunning
        running.isHidden = !commandRunning
        if busy && window != nil { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        if commandRunning && window != nil { running.startAnimation(nil) } else { running.stopAnimation(nil) }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateBusy() }
    override func layout() {
        super.layout()
        let measured = metrics
        let captionHeight = measured.caption
        let titleHeight = measured.title
        let topHeight = measured.top
        icon.frame = NSRect(x: 12, y: 8 + (topHeight - 24) / 2, width: 24, height: 24)
        running.frame = icon.frame.insetBy(dx: 4, dy: 4)
        title.frame = NSRect(x: 42, y: 8 + (subtitle.isHidden ? (topHeight - titleHeight) / 2 : 0), width: max(0, bounds.width - 78), height: titleHeight)
        subtitle.frame = NSRect(x: 42, y: title.frame.maxY + 1, width: max(0, bounds.width - 78), height: captionHeight)
        refresh.frame = NSRect(x: max(0, bounds.width - 30), y: 8 + (topHeight - 18) / 2, width: 18, height: 18)
        spinner.frame = refresh.frame
        let pathY = 8 + topHeight + 6
        copy.frame = NSRect(x: max(0, bounds.width - 28), y: pathY, width: 16, height: captionHeight)
        reveal.frame = NSRect(x: max(0, bounds.width - 48), y: pathY, width: 16, height: captionHeight)
        path.frame = NSRect(x: 12, y: pathY, width: max(0, bounds.width - 66), height: captionHeight)
    }
}

final class SessionInfoAgentView: NSView {
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        addSubview(dot)
        addSubview(label)
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingTail
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ data: SessionInfoAgentData) {
        dot.layer?.backgroundColor = data.color.cgColor
        let font = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .regular)
        let text = NSMutableAttributedString(string: data.kind.displayName + " · ", attributes: [.font: font, .foregroundColor: Theme.foreground])
        text.append(NSAttributedString(string: L10n.t(data.status.displayKey), attributes: [.font: font, .foregroundColor: data.color]))
        label.attributedStringValue = text
        setAccessibilityLabel(L10n.t("Agent Status") + ": " + text.string)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        dot.frame = NSRect(x: 16, y: (bounds.height - 6) / 2, width: 6, height: 6)
        let height = max(18, ceil((label.font ?? .systemFont(ofSize: SidebarTypography.bodySize)).ascender - (label.font ?? .systemFont(ofSize: SidebarTypography.bodySize)).descender))
        label.frame = NSRect(x: 28, y: (bounds.height - height) / 2, width: max(0, bounds.width - 38), height: height)
    }
}
