import AppKit

/// 右侧 Project 面板顶部头区：项目图标按钮、行内编辑名称/描述、刷新按钮与路径快捷栏。
final class NativeProjectHeaderView: NSView, NSTextFieldDelegate {
    private let dragBackground: NSView
    private let iconButton = HeaderIconButton()
    private let iconPreview = NativeProjectIconPreview()
    private let nameBox = InlineEditableBox()
    private let descBox = InlineEditableBox()
    private let refreshButton = NativeSidebarButton()
    private let spinner = NSProgressIndicator()
    private let pathLabel = NSTextField(labelWithString: "")
    private let terminalButton = NativeSidebarButton()
    private let finderButton = NativeSidebarButton()
    private let copyButton = NativeSidebarButton()

    private weak var project: Project?
    private var currentProjectID: UUID?
    private var rootPath = ""
    private var shellCount = 0
    private var isRefreshing = false
    private var cancellingEdit = false

    var onPickIcon: (Project, NSWindow) -> Void = { NativeProjectIconPicker.present(for: $0, in: $1) }
    var onRefresh: () -> Void = {}
    var onOpenTerminal: (String) -> Void = { _ in }

    override var isFlipped: Bool { true }

    private var metrics: (nameHeight: CGFloat, descHeight: CGFloat, pathHeight: CGFloat) {
        let nameFont = nameBox.field.font ?? .monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .semibold)
        let descFont = descBox.field.font ?? .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
        let nameH = max(20, ceil(nameFont.ascender - nameFont.descender) + 4)
        let descH = max(18, ceil(descFont.ascender - descFont.descender) + 4)
        return (nameH, descH, descH)
    }

    var preferredHeight: CGFloat {
        let m = metrics
        return 8 + max(32, m.nameHeight + 1 + m.descHeight) + 6 + m.pathHeight + 8
    }

    init(dragBackground: NSView = WindowDragNSView()) {
        self.dragBackground = dragBackground
        super.init(frame: .zero)
        addSubview(dragBackground)

        iconButton.addSubview(iconPreview)
        iconButton.onInvoke = { [weak self] in
            guard let self, let project, let window else { return }
            onPickIcon(project, window)
        }

        nameBox.field.delegate = self
        descBox.field.delegate = self
        nameBox.field.placeholderString = L10n.t("Project Name")

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true

        refreshButton.onInvoke = { [weak self] in
            guard let self else { return }
            // 先提交正在进行的文本编辑（如名称、描述或版本号），下一拍再重读磁盘。
            window?.makeFirstResponder(nil)
            DispatchQueue.main.async { [weak self] in
                self?.onRefresh()
            }
        }

        pathLabel.usesSingleLineMode = true
        pathLabel.lineBreakMode = .byTruncatingHead
        pathLabel.isSelectable = true

        terminalButton.onInvoke = { [weak self] in
            guard let self, !rootPath.isEmpty else { return }
            onOpenTerminal(rootPath)
        }
        finderButton.onInvoke = { [weak self] in
            guard let self, !rootPath.isEmpty else { return }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rootPath)])
        }
        copyButton.onInvoke = { [weak self] in
            guard let self, !rootPath.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(rootPath, forType: .string)
        }

        [iconButton, nameBox, descBox, refreshButton, spinner, pathLabel, terminalButton, finderButton, copyButton]
            .forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(project: Project?, rootPath: String, shellCount: Int, isRefreshing: Bool) {
        let projectChanged = currentProjectID != project?.id
        self.project = project
        self.currentProjectID = project?.id
        self.rootPath = rootPath
        self.shellCount = shellCount
        self.isRefreshing = isRefreshing

        if projectChanged {
            if nameBox.field.currentEditor() != nil { nameBox.field.abortEditing() }
            if descBox.field.currentEditor() != nil { descBox.field.abortEditing() }
        }

        iconButton.toolTip = L10n.t("Set Project Icon")
        iconButton.setAccessibilityLabel(iconButton.toolTip)
        let effectiveIcon = project?.icon ?? .sfSymbol("shippingbox")
        iconPreview.configure(effectiveIcon, size: 22, tint: Theme.cursor)

        let bodyFont = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .semibold)
        let captionFont = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
        nameBox.field.font = bodyFont
        nameBox.field.textColor = Theme.foreground
        nameBox.field.placeholderString = L10n.t("Project Name")
        nameBox.field.setAccessibilityLabel(L10n.t("Project Name"))
        if nameBox.field.currentEditor() == nil {
            nameBox.field.stringValue = project?.name ?? ""
        }

        descBox.field.font = captionFont
        descBox.field.textColor = Theme.secondaryForeground
        updateDescriptionPlaceholder()
        descBox.field.setAccessibilityLabel(L10n.t("Description"))
        if descBox.field.currentEditor() == nil {
            descBox.field.stringValue = project?.description ?? ""
        }

        let helpText = isRefreshing ? L10n.t("Refreshing…") : L10n.t("Refresh")
        refreshButton.configure("arrow.clockwise", label: helpText)
        refreshButton.isEnabled = !isRefreshing
        refreshButton.isHidden = isRefreshing
        spinner.isHidden = !isRefreshing
        if isRefreshing && window != nil { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }

        let displayedPath: String
        if rootPath.isEmpty {
            displayedPath = "—"
        } else if AppSettings.shared.displayShortDirPath {
            displayedPath = (rootPath as NSString).abbreviatingWithTildeInPath
        } else {
            displayedPath = rootPath
        }
        pathLabel.stringValue = displayedPath
        pathLabel.font = captionFont
        pathLabel.textColor = Theme.secondaryForeground
        pathLabel.toolTip = rootPath

        terminalButton.configure("terminal", label: L10n.t("Open Terminal"))
        finderButton.configure("finder", label: L10n.t("Open in Finder"))
        copyButton.configure("doc.on.doc", label: L10n.t("Copy Path"))
        for button in [terminalButton, finderButton, copyButton] {
            button.isEnabled = !rootPath.isEmpty
        }

        refreshAppearance()
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if isRefreshing && window != nil { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        nameBox.refreshStyle()
        descBox.refreshStyle()
        nameBox.field.textColor = Theme.foreground
        descBox.field.textColor = Theme.secondaryForeground
        pathLabel.textColor = Theme.secondaryForeground
    }

    private func updateDescriptionPlaceholder() {
        if descBox.isFocused {
            descBox.field.placeholderString = L10n.t("Description")
        } else if let desc = project?.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            descBox.field.placeholderString = desc
        } else if shellCount > 0 {
            descBox.field.placeholderString = shellCount == 1
                ? L10n.t("1 session")
                : L10n.format("%d sessions", shellCount)
        } else {
            descBox.field.placeholderString = L10n.t("Add description...")
        }
    }

    override func layout() {
        super.layout()
        dragBackground.frame = bounds
        let width = bounds.width
        let m = metrics
        let topHeight = max(32, m.nameHeight + 1 + m.descHeight)

        iconButton.frame = NSRect(x: 12, y: 8 + floor((topHeight - 32) / 2), width: 32, height: 32)
        iconPreview.frame = NSRect(x: 4, y: 4, width: 24, height: 24)

        refreshButton.frame = NSRect(x: max(12, width - 34), y: 8 + floor((topHeight - 22) / 2), width: 22, height: 22)
        spinner.frame = refreshButton.frame

        let textX: CGFloat = 48
        let textWidth = max(0, refreshButton.frame.minX - textX - 4)
        nameBox.frame = NSRect(x: textX, y: 8, width: textWidth, height: m.nameHeight)
        descBox.frame = NSRect(x: textX, y: nameBox.frame.maxY + 1, width: textWidth, height: m.descHeight)

        let pathY = 8 + topHeight + 6
        let buttonWidth: CGFloat = 22
        let spacing: CGFloat = 4
        var bx = width - 12 - buttonWidth
        for button in [copyButton, finderButton, terminalButton] {
            button.frame = NSRect(x: bx, y: pathY + floor((m.pathHeight - 22) / 2), width: buttonWidth, height: 22)
            bx -= (buttonWidth + spacing)
        }
        pathLabel.frame = NSRect(x: 12, y: pathY + 2, width: max(0, terminalButton.frame.minX - 18), height: m.pathHeight - 2)
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidBeginEditing(_ notification: Notification) {
        if notification.object as? NSTextField === nameBox.field {
            nameBox.isFocused = true
        } else if notification.object as? NSTextField === descBox.field {
            descBox.isFocused = true
            updateDescriptionPlaceholder()
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if notification.object as? NSTextField === nameBox.field {
            nameBox.isFocused = false
            if !cancellingEdit { commitName() }
        } else if notification.object as? NSTextField === descBox.field {
            descBox.isFocused = false
            if !cancellingEdit { commitDescription() }
            updateDescriptionPlaceholder()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if control === nameBox.field {
                commitName()
            } else if control === descBox.field {
                commitDescription()
            }
            window?.makeFirstResponder(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancellingEdit = true
            defer { cancellingEdit = false }
            if control === nameBox.field {
                nameBox.field.stringValue = project?.name ?? ""
            } else if control === descBox.field {
                descBox.field.stringValue = project?.description ?? ""
            }
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }

    private func commitName() {
        guard let project else { return }
        let trimmed = nameBox.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            project.customName = nil
            nameBox.field.stringValue = project.name
        } else {
            project.customName = trimmed
            project.useAutoTitle = false
        }
    }

    private func commitDescription() {
        guard let project else { return }
        let trimmed = descBox.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        project.description = trimmed.isEmpty ? nil : trimmed
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard project != nil, !rootPath.isEmpty else { return nil }
        let menu = NSMenu()
        menu.addItem(NativeMenuAction.item(title: L10n.t("Copy Path")) { [rootPath] in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(rootPath, forType: .string)
        })
        return menu
    }
}

private final class HeaderIconButton: NSButton {
    var onInvoke: () -> Void = {}
    private var hovered = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        isBordered = false
        title = ""
        focusRingType = .none
        target = self
        action = #selector(invoke)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; refreshFill() }
    override func mouseExited(with event: NSEvent) { hovered = false; refreshFill() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshFill() }
    private func refreshFill() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(hovered ? 0.08 : 0).cgColor
        }
    }
    @objc private func invoke() { onInvoke() }
}

private final class InlineEditableBox: NSView {
    let field = NSTextField()
    var isFocused = false { didSet { refreshStyle() } }
    private var hovered = false
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        addSubview(field)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; refreshStyle() }
    override func mouseExited(with event: NSEvent) { hovered = false; refreshStyle() }

    func refreshStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let alpha: CGFloat = isFocused ? 0.06 : (hovered ? 0.04 : 0)
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(alpha).cgColor
            layer?.borderWidth = isFocused ? 1 : 0
            layer?.borderColor = isFocused ? Theme.cursor.withAlphaComponent(0.6).cgColor : nil
        }
    }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: 4, y: 2, width: max(0, bounds.width - 8), height: max(0, bounds.height - 4))
    }
}
