import AppKit

final class NativeProjectSidebarRow: NSView, NSTextFieldDelegate {
    private let icon = NativeProjectIconPreview()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let shortcut = NSTextField(labelWithString: "")
    private let groupBadge = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let statusSpinner = NSProgressIndicator()
    private let iconSpinner = NSProgressIndicator()
    private let close = NativeSidebarButton()
    private let unarchive = NativeSidebarButton()
    private weak var project: Project?
    private var selected = false
    private var hovering = false
    private var searchBadgeText: String?
    private var searchBadgeIsArchived = false
    private var tracking: NSTrackingArea?
    private var start: NSPoint?
    private var dragged = false
    private var editor: NSTextField?
    private var editingDescription = false
    var onSelect: () -> Void = {}
    var onClose: () -> Void = {}
    var onUnarchive: () -> Void = {}
    var onDrag: (NSEvent) -> Void = { _ in }
    var onFinishDrag: () -> Void = {}
    var onMenu: () -> NSMenu? = { nil }
    var onEditingChanged: () -> Void = {}
    var isEditing: Bool { editor != nil }
    var showsDescriptionEditor: Bool { isEditing && editingDescription }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        for label in [title, subtitle, shortcut, groupBadge] {
            label.usesSingleLineMode = true
            label.lineBreakMode = .byTruncatingTail
        }
        subtitle.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        shortcut.font = subtitle.font
        shortcut.textColor = .tertiaryLabelColor
        shortcut.alignment = .right
        groupBadge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        groupBadge.alignment = .center
        groupBadge.wantsLayer = true
        groupBadge.layer?.cornerRadius = 4
        groupBadge.isHidden = true
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        for spinner in [statusSpinner, iconSpinner] {
            spinner.style = .spinning
            spinner.controlSize = .mini
            spinner.isDisplayedWhenStopped = false
            spinner.isHidden = true
        }
        [icon, title, subtitle, shortcut, groupBadge, dot, statusSpinner, iconSpinner, close, unarchive].forEach { addSubview($0) }
        close.onInvoke = { [weak self] in self?.onClose() }
        unarchive.onInvoke = { [weak self] in self?.onUnarchive() }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(project: Project, manager: TerminalManager, selected: Bool, index: Int,
                   searchBadge: String? = nil, isArchivedBadge: Bool = false) {
        self.project = project
        self.selected = selected
        self.searchBadgeText = searchBadge
        self.searchBadgeIsArchived = isArchivedBadge
        title.stringValue = project.name
        title.font = .monospacedDigitSystemFont(ofSize: project.isArchived ? SidebarTypography.sectionSize : SidebarTypography.bodySize, weight: .regular)
        subtitle.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .regular)
        shortcut.font = subtitle.font
        title.textColor = selected ? Theme.foreground : Theme.secondaryForeground
        subtitle.stringValue = project.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        subtitle.textColor = Theme.secondaryForeground
        shortcut.stringValue = (searchBadge == nil && !project.isArchived && index < 9) ? "⌘\(index + 1)" : ""
        groupBadge.stringValue = searchBadge ?? ""
        setAccessibilityLabel(searchBadge.map { "\(project.name), \($0)" } ?? project.name)
        setAccessibilitySelected(selected)
        close.configure("xmark", label: L10n.t("Close Project"))
        unarchive.configure("tray.and.arrow.up", label: L10n.t("Unarchive Project"))
        icon.configure(project.icon, size: project.isArchived ? 15 : 22,
                       tint: selected ? Theme.cursor : Theme.secondaryForeground)
        refreshStatus(manager: manager)
        refreshChrome()
    }

    func refreshStatus(manager: TerminalManager) {
        guard let project else { return }
        let name = project.name
        if title.stringValue != name {
            title.stringValue = name
            setAccessibilityLabel(name)
        }
        let oldIndicators = (dot.isHidden, statusSpinner.isHidden)
        let generating = LocalAIIconTaskStore.shared.isRunning(project.id) || LocalAIProjectMetaTaskStore.shared.isRunning(project.id)
        showSpinner(iconSpinner, generating)
        icon.alphaValue = generating ? 0.25 : 1
        let watcher = AgentWatcher.shared
        let running = project.tabs.contains { $0.isTaskRunning || $0.sessions.contains {
            $0.isTaskRunning || manager.isRightSidebarCommandRunning(sessionID: $0.id)
        } }
        let statuses = project.sessions.map { watcher.snapshot(for: $0.id)?.status }
        let blocked = !running && statuses.contains(.blocked)
        let working = !running && !blocked && statuses.contains(.working)
        let unread = running || blocked || working ? 0 : watcher.unreadCount(for: project)
        let color: NSColor? = blocked ? .systemOrange : working ? .systemGreen : unread > 0 ? .systemBlue : nil
        let statusLabel = running ? L10n.t("Running") : blocked ? L10n.t("Blocked") : working ? L10n.t("Working") :
            unread > 0 ? L10n.format("%lld unread", Int64(unread)) : ""
        if accessibilityValue() as? String != statusLabel { setAccessibilityValue(statusLabel) }
        dot.isHidden = color == nil
        effectiveAppearance.performAsCurrentDrawingAppearance { dot.layer?.backgroundColor = color?.cgColor }
        if working && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if dot.layer?.animation(forKey: "pulse") == nil {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1
                pulse.toValue = 0.42
                pulse.duration = 0.65
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                dot.layer?.add(pulse, forKey: "pulse")
            }
        } else { dot.layer?.removeAnimation(forKey: "pulse") }
        showSpinner(statusSpinner, running)
        if oldIndicators != (dot.isHidden, statusSpinner.isHidden) { refreshChrome() }
    }

    func reset() {
        let old = editor
        editor = nil
        old?.removeFromSuperview()
        project = nil
        icon.reset()
        cancelPress()
        hovering = false
        searchBadgeText = nil
        searchBadgeIsArchived = false
        groupBadge.stringValue = ""
        showSpinner(iconSpinner, false)
        showSpinner(statusSpinner, false)
        dot.layer?.removeAnimation(forKey: "pulse")
    }

    private func showSpinner(_ spinner: NSProgressIndicator, _ running: Bool) {
        guard spinner.isHidden == running else { return }
        spinner.isHidden = !running
        if running { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshChrome()
    }

    private func refreshChrome() {
        close.isHidden = !hovering || isEditing
        unarchive.isHidden = close.isHidden || project?.isArchived != true
        let showAccessory = !hovering && !isEditing && dot.isHidden && statusSpinner.isHidden
        groupBadge.isHidden = !showAccessory || searchBadgeText == nil
        shortcut.isHidden = !showAccessory || searchBadgeText != nil || shortcut.stringValue.isEmpty
        title.isHidden = isEditing && !editingDescription
        subtitle.isHidden = project?.isArchived == true || showsDescriptionEditor || subtitle.stringValue.isEmpty
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = !selected && hovering ? NSColor.labelColor.withAlphaComponent(0.05).cgColor : nil
            if searchBadgeIsArchived {
                groupBadge.textColor = .systemOrange
                groupBadge.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
            } else {
                groupBadge.textColor = .secondaryLabelColor
                groupBadge.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            }
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size: CGFloat = project?.isArchived == true ? 16 : 24
        let centerY = bounds.midY
        icon.frame = NSRect(x: 8, y: centerY - size / 2, width: size, height: size)
        iconSpinner.frame = icon.frame
        let leading = size + 14
        var trailing = max(leading + 1, bounds.width - 6)
        for button in [close, unarchive] where !button.isHidden {
            trailing -= 18
            button.frame = NSRect(x: trailing, y: centerY - 9, width: 18, height: 18)
        }
        if !statusSpinner.isHidden || !dot.isHidden {
            trailing -= 18
            statusSpinner.frame = NSRect(x: trailing, y: centerY - 7, width: 14, height: 14)
            dot.frame = NSRect(x: trailing + 4, y: centerY - 3, width: 6, height: 6)
        } else if !groupBadge.isHidden {
            let badgeWidth = min(76, ceil((groupBadge.cell?.cellSize ?? groupBadge.intrinsicContentSize).width) + 10)
            trailing -= badgeWidth
            groupBadge.frame = NSRect(x: trailing, y: centerY - 8, width: badgeWidth, height: 16)
        } else if !shortcut.isHidden {
            trailing -= 29
            shortcut.frame = NSRect(x: trailing, y: centerY - 7, width: 28, height: 14)
        }
        let width = max(0, trailing - leading - 2)
        let doubleLine = !subtitle.isHidden || showsDescriptionEditor
        let titleHeight = max(16, title.intrinsicContentSize.height)
        let subtitleHeight = max(14, subtitle.intrinsicContentSize.height)
        let editorHeight = max(20, titleHeight + 4)
        let secondLineHeight = showsDescriptionEditor ? editorHeight : subtitleHeight
        let y = doubleLine ? max(1, centerY - (titleHeight + secondLineHeight + 1) / 2) : centerY - titleHeight / 2
        title.frame = NSRect(x: leading, y: y, width: width, height: titleHeight)
        subtitle.frame = NSRect(x: leading, y: y + titleHeight + 1, width: width, height: subtitleHeight)
        editor?.frame = NSRect(x: leading, y: editingDescription ? y + titleHeight + 1 : centerY - editorHeight / 2,
                               width: width, height: editorHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        tracking = next
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; refreshChrome() }
    override func mouseExited(with event: NSEvent) { hovering = false; refreshChrome() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let target = super.hitTest(point) else { return nil }
        if target === close || target === unarchive || target === editor { return target }
        return self
    }

    override func mouseDown(with event: NSEvent) { start = event.locationInWindow; dragged = false }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = event.locationInWindow
        guard dragged || hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
        dragged = true
        onDrag(event)
    }
    override func mouseUp(with event: NSEvent) {
        if dragged { onFinishDrag() }
        else if start != nil, bounds.contains(convert(event.locationInWindow, from: nil)) { onSelect() }
        cancelPress()
    }
    func cancelPress() { start = nil; dragged = false }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu() }
    override func accessibilityPerformPress() -> Bool { onSelect(); return true }

    func beginEdit(projectID: UUID, description: Bool) {
        guard editor == nil, let project, project.id == projectID, window != nil else { return }
        editingDescription = description
        let field = NSTextField(string: description ? project.description ?? "" : project.name)
        field.isSelectable = true
        field.isEditable = true
        field.font = title.font
        field.delegate = self
        field.setAccessibilityLabel(L10n.t(description ? "Description" : "Rename…"))
        editor = field
        addSubview(field)
        refreshChrome()
        onEditingChanged()
        layoutSubtreeIfNeeded()
        field.selectText(nil)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { finishEdit(commit: false); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) { finishEdit(commit: true); return true }
        return false
    }
    func controlTextDidEndEditing(_ notification: Notification) { finishEdit(commit: true) }
    private func finishEdit(commit: Bool) {
        guard let field = editor else { return }
        let text = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        editor = nil
        field.removeFromSuperview()
        if commit, let project {
            if editingDescription { project.description = text.isEmpty ? nil : text }
            else {
                project.customName = text.isEmpty ? nil : text
                if !text.isEmpty { project.useAutoTitle = false }
            }
        }
        refreshChrome()
        onEditingChanged()
    }
}
