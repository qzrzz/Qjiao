import AppKit

/// Persistent native controls for Git navigation, status and commit composition.
final class NativeGitPanelControls: NSView, NSTextFieldDelegate {
    enum Action: Hashable {
        case branchMenu, moreMenu, filter, refresh, createBranch, cancelBranch, clearFilter
        case operationOutput, dismissOperation, rebase, push, commitMenu, commit, sync, generate
        case retry, initialize, chooseRoot, clearRoot
    }

    enum Edit {
        case message(String), filter(String), branch(String)
    }

    struct Button {
        let title: String
        var symbol = ""
        var help = ""
        var enabled = true
        var busy = false
        var prominent = false
    }

    struct Banner {
        let title: String
        let symbol: String
        let tint: NSColor
        var busy = false
        var output = ""
        var recovery = ""
        var hasRecoveryAction = false
    }

    struct EmptyState {
        let title: String
        let text: String
        let symbol: String
        var diagnostic = ""
        var actions: [Action] = []
    }

    struct Configuration {
        var branch = ""
        var path = ""
        var repository = false
        var tracking = ""
        var trackingSymbol = ""
        var incoming = 0
        var operation: Banner?
        var repositoryNotice: Banner?
        var empty: EmptyState?
        var branchDraft: String?
        var filter: String?
        var commitMessage = ""
        var commitPlaceholder = ""
        var aiError = ""
        var buttons: [Action: Button] = [:]
    }

    private let background = WindowDragNSView()
    private let branchTitle = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")
    private let tracking = NSTextField(labelWithString: "")
    private let trackingIcon = NSImageView()
    private let incoming = NSTextField(labelWithString: "")
    private let operation = GitPanelBanner()
    private let repositoryNotice = GitPanelBanner()
    private let branchDraft = NSTextField()
    private let filter = NSTextField()
    private let message = NativeGitMessageEditor()
    private let aiError = NSTextField(wrappingLabelWithString: "")
    private let emptyIcon = NSImageView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptyDetail = NSTextField(wrappingLabelWithString: "")
    private let diagnostics = NativeGitMessageEditor()
    private var buttons: [Action: GitPanelActionButton] = [:]
    private var data = Configuration()
    private(set) var chromeHeight: CGFloat = 40

    var onAction: (Action) -> Void = { _ in }
    var onText: (Edit) -> Void = { _ in }
    var menuForAction: (Action) -> NSMenu? = { _ in nil }
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        addSubview(background)
        for view in [branchTitle, path, tracking, incoming, trackingIcon, operation, repositoryNotice,
                     branchDraft, filter, message, aiError, emptyIcon, emptyTitle, emptyDetail, diagnostics] {
            addSubview(view)
        }
        for action in [Action.branchMenu, .moreMenu, .filter, .refresh, .createBranch, .cancelBranch, .clearFilter,
                       .operationOutput, .dismissOperation, .rebase, .push, .commitMenu, .commit, .sync, .generate,
                       .retry, .initialize, .chooseRoot, .clearRoot] {
            let button = GitPanelActionButton()
            buttons[action] = button
            button.onPress = { [weak self, weak button] in
                guard let self, let button else { return }
                if [.branchMenu, .moreMenu, .commitMenu].contains(action) {
                    menuForAction(action)?.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
                } else { onAction(action) }
            }
            addSubview(button)
        }
        for label in [path, tracking, incoming, aiError, emptyDetail] {
            label.textColor = .secondaryLabelColor
        }
        for label in [branchTitle, path, tracking, incoming, emptyTitle] { label.lineBreakMode = .byTruncatingMiddle }
        branchTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        emptyTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        aiError.textColor = .systemRed
        emptyTitle.alignment = .center
        emptyDetail.alignment = .center
        trackingIcon.imageScaling = .scaleProportionallyDown
        for field in [branchDraft, filter] {
            field.delegate = self
            field.font = .systemFont(ofSize: 12)
        }
        message.borderType = .bezelBorder
        message.onChange = { [weak self] in self?.onText(.message($0)) }
        message.editor.onCommit = { [weak self] in self?.onAction(.commit) }
        diagnostics.editor.isEditable = false
        diagnostics.editor.isSelectable = true
        diagnostics.borderType = .bezelBorder
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func resetDraft() { message.resetEditingContext() }

    func configure(_ data: Configuration) {
        let focusBranch = self.data.branchDraft == nil && data.branchDraft != nil
        let focusFilter = self.data.filter == nil && data.filter != nil
        self.data = data
        for (action, button) in buttons {
            button.isHidden = data.buttons[action] == nil
            if let style = data.buttons[action] { button.configure(style) }
        }
        branchTitle.stringValue = data.branch
        path.stringValue = data.path
        path.toolTip = data.path
        path.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .regular)
        tracking.font = path.font
        incoming.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .medium)
        tracking.stringValue = data.tracking
        trackingIcon.image = NSImage(systemSymbolName: data.trackingSymbol, accessibilityDescription: nil)
        trackingIcon.contentTintColor = .tertiaryLabelColor
        incoming.stringValue = "↓\(data.incoming)"
        incoming.setAccessibilityLabel(L10n.format("%lld incoming commits", Int64(data.incoming)))
        for view in [tracking, trackingIcon] { view.isHidden = data.tracking.isEmpty }
        incoming.isHidden = data.incoming == 0 || data.tracking.isEmpty
        operation.configure(data.operation)
        repositoryNotice.configure(data.repositoryNotice)
        branchDraft.placeholderString = L10n.t("New branch name")
        filter.placeholderString = L10n.t("Filter changed files")
        set(branchDraft, value: data.branchDraft)
        set(filter, value: data.filter)
        aiError.stringValue = data.aiError
        aiError.font = .systemFont(ofSize: SidebarTypography.captionSize)
        aiError.isHidden = !data.repository || data.aiError.isEmpty
        message.update(text: data.commitMessage, placeholder: data.commitPlaceholder)
        message.isHidden = !data.repository
        message.editor.setAccessibilityLabel(L10n.t("Commit Message"))

        if let empty = data.empty {
            emptyIcon.image = NSImage(systemSymbolName: empty.symbol, accessibilityDescription: nil)
            emptyIcon.contentTintColor = empty.diagnostic.isEmpty ? .tertiaryLabelColor : .systemRed
            emptyTitle.stringValue = empty.title
            emptyDetail.stringValue = empty.text
            emptyDetail.font = .systemFont(ofSize: SidebarTypography.captionSize)
            diagnostics.update(text: empty.diagnostic, placeholder: "")
            diagnostics.isHidden = empty.diagnostic.isEmpty
        } else { diagnostics.isHidden = true }
        for view in [emptyIcon, emptyTitle, emptyDetail] { view.isHidden = data.empty == nil }
        chromeHeight = measure()
        needsLayout = true
        if focusBranch { window?.makeFirstResponder(branchDraft) }
        else if focusFilter { window?.makeFirstResponder(filter) }
    }

    private func set(_ field: NSTextField, value: String?) {
        field.isHidden = value == nil
        if let editor = field.currentEditor() as? NSTextView {
            if let value, !editor.hasMarkedText(), editor.string != value { editor.string = value }
            else if value == nil { window?.makeFirstResponder(nil) }
        } else if let value, field.stringValue != value { field.stringValue = value }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        let text = field.currentEditor()?.string ?? field.stringValue
        if field === filter { onText(.filter(text)) }
        else if field === branchDraft { onText(.branch(text)) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if control === branchDraft, commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onAction(.createBranch)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onAction(control === filter ? .filter : .cancelBranch)
            return true
        }
        return false
    }

    private func measure() -> CGFloat {
        var height: CGFloat = 43 + operation.height
        if data.repository {
            height += (data.tracking.isEmpty ? 0 : 28) + repositoryNotice.height
            if data.branchDraft != nil { height += 34 }
            height += 62 + 31
            if !data.aiError.isEmpty { height += 41 }
            if data.buttons[.sync] != nil { height += 31 }
            if data.filter != nil { height += 32 }
        }
        return height
    }

    override func layout() {
        super.layout()
        background.frame = bounds
        let width = bounds.width
        let w = max(0, width - 20)
        var right = width - 9
        for action in [Action.moreMenu, .refresh, .filter] where buttons[action]?.isHidden == false {
            right -= 25
            place(action, x: right, y: 8, width: 24, height: 24)
        }
        place(.branchMenu, x: 8, y: 8, width: max(0, right - 8), height: 28)
        if let button = buttons[.branchMenu], !button.isHidden {
            // Only the icon occupies the start of the wide branch button.
            button.imagePosition = .imageLeading
            button.alignment = .left
        }
        let lead: CGFloat = data.buttons[.branchMenu] != nil ? 34 : 12
        branchTitle.frame = NSRect(x: lead, y: 5, width: max(0, right - lead), height: 17)
        path.frame = NSRect(x: lead, y: 23, width: max(0, right - lead), height: 15)
        var y: CGFloat = 43
        operation.frame = NSRect(x: 10, y: y, width: w, height: operation.height)
        if operation.height > 0 {
            var x = width - 10
            for action in [Action.dismissOperation, .operationOutput] where buttons[action]?.isHidden == false {
                x -= 23
                place(action, x: x, y: y + 4, width: 22, height: 20)
            }
            operation.trailing = width - 10 - x
            if buttons[.rebase]?.isHidden == false {
                place(.rebase, x: 17, y: y + operation.height - 31, width: max(0, w - 14), height: 24)
            }
            y += operation.height
        }
        if data.repository {
            if !data.tracking.isEmpty {
                right = width - 10
                if buttons[.push]?.isHidden == false {
                    right -= 48
                    place(.push, x: right, y: y, width: 48, height: 22)
                }
                if data.incoming > 0 {
                    right -= 41
                    incoming.frame = NSRect(x: right, y: y + 3, width: 38, height: 17)
                }
                trackingIcon.frame = NSRect(x: 11, y: y + 4, width: 14, height: 14)
                tracking.frame = NSRect(x: 31, y: y + 3, width: max(0, right - 33), height: 17)
                y += 28
            }
            repositoryNotice.frame = NSRect(x: 10, y: y, width: w, height: repositoryNotice.height)
            y += repositoryNotice.height
            if !branchDraft.isHidden {
                branchDraft.frame = NSRect(x: 10, y: y, width: max(0, w - 92), height: 25)
                place(.createBranch, x: width - 100, y: y, width: 66, height: 25)
                place(.cancelBranch, x: width - 32, y: y, width: 22, height: 25)
                y += 34
            }
            message.frame = NSRect(x: 10, y: y, width: max(0, w - 31), height: 57)
            place(.generate, x: width - 38, y: y, width: 28, height: 28)
            y += 62
            if !aiError.isHidden {
                aiError.frame = NSRect(x: 10, y: y, width: w, height: 39)
                y += 41
            }
            place(.commit, x: 10, y: y, width: max(0, w - 32), height: 27)
            place(.commitMenu, x: width - 38, y: y, width: 28, height: 27)
            y += 31
            if buttons[.sync]?.isHidden == false {
                place(.sync, x: 10, y: y, width: w, height: 27)
                y += 31
            }
            if !filter.isHidden {
                filter.frame = NSRect(x: 10, y: y, width: max(0, w - 25), height: 25)
                place(.clearFilter, x: width - 32, y: y, width: 22, height: 25)
            }
        } else if let empty = data.empty {
            layoutEmpty(empty, width: width, start: y)
        }
    }

    private func layoutEmpty(_ empty: EmptyState, width: CGFloat, start: CGFloat) {
        let w = max(0, width - 32)
        let outputHeight = diagnostics.isHidden ? 0 : min(143, max(0, bounds.height - start - 148))
        let contentHeight = 111 + outputHeight + CGFloat(empty.actions.count) * 30
        var y = max(start + 6, start + (bounds.height - start - contentHeight) / 2)
        emptyIcon.frame = NSRect(x: (width - 28) / 2, y: y, width: 28, height: 27)
        y += 34
        emptyTitle.frame = NSRect(x: 16, y: y, width: w, height: 20)
        y += 22
        emptyDetail.frame = NSRect(x: 16, y: y, width: w, height: empty.text.isEmpty ? 0 : 46)
        if !empty.text.isEmpty { y += 49 }
        diagnostics.frame = NSRect(x: 16, y: y, width: w, height: outputHeight)
        if outputHeight > 0 { y += outputHeight + 7 }
        for action in empty.actions {
            place(action, x: 16, y: y, width: w, height: 26)
            y += 30
        }
    }

    private func place(_ action: Action, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        buttons[action]?.frame = NSRect(x: x, y: y, width: max(0, width), height: height)
    }
}

private final class GitPanelActionButton: NSButton {
    var onPress: () -> Void = {}
    private let spinner = NSProgressIndicator()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(invoke)
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        addSubview(spinner)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ style: NativeGitPanelControls.Button) {
        title = style.title
        bezelUpdate(style)
        toolTip = style.help.isEmpty ? style.title : style.help
        setAccessibilityLabel(toolTip)
        isEnabled = style.enabled
        if style.busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        image = !style.busy && !style.symbol.isEmpty
            ? NSImage(systemSymbolName: style.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .medium)) : nil
        imagePosition = style.title.isEmpty ? .imageOnly : style.symbol.isEmpty ? .noImage : .imageLeading
    }

    private func bezelUpdate(_ style: NativeGitPanelControls.Button) {
        bezelStyle = .rounded
        isBordered = style.prominent || !style.title.isEmpty
        bezelColor = style.prominent ? Theme.cursor : nil
        font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .medium)
        contentTintColor = style.prominent ? .white : .secondaryLabelColor
    }

    override func layout() {
        super.layout()
        spinner.frame = NSRect(x: title.isEmpty && alignment != .left ? bounds.midX - 6 : 4,
                               y: bounds.midY - 6, width: 12, height: 12)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    @objc private func invoke() { onPress() }
}

private final class GitPanelBanner: NSView {
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let spinner = NSProgressIndicator()
    private let output = NativeGitMessageEditor()
    private let recovery = NSTextField(wrappingLabelWithString: "")
    private(set) var height: CGFloat = 0
    var trailing: CGFloat = 0 { didSet { if oldValue != trailing { needsLayout = true } } }
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        label.lineBreakMode = .byTruncatingTail
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        output.editor.isEditable = false
        output.editor.isSelectable = true
        output.editor.setAccessibilityLabel(L10n.t("Git Output"))
        [label, icon, spinner, output, recovery].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ banner: NativeGitPanelControls.Banner?) {
        isHidden = banner == nil
        guard let banner else { height = 0; spinner.stopAnimation(nil); return }
        label.stringValue = banner.title
        label.toolTip = banner.title
        label.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .medium)
        label.textColor = banner.tint
        icon.image = NSImage(systemSymbolName: banner.symbol, accessibilityDescription: nil)
        icon.contentTintColor = banner.tint
        icon.isHidden = banner.busy
        if banner.busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        recovery.font = .systemFont(ofSize: SidebarTypography.sectionSize)
        recovery.textColor = .secondaryLabelColor
        recovery.stringValue = banner.recovery
        output.update(text: banner.output, placeholder: "")
        output.isHidden = banner.output.isEmpty
        recovery.isHidden = banner.recovery.isEmpty
        height = 29 + (output.isHidden ? 0 : 94) + (recovery.isHidden ? 0 : banner.hasRecoveryAction ? 71 : 43)
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = banner.tint.withAlphaComponent(0.09).cgColor }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 14)
        icon.frame = NSRect(x: 7, y: 6, width: 15, height: 15)
        spinner.frame = icon.frame
        label.frame = NSRect(x: 26, y: 5, width: max(0, width - 20 - trailing), height: 19)
        output.frame = NSRect(x: 7, y: 29, width: width, height: output.isHidden ? 0 : 90)
        recovery.frame = NSRect(x: 7, y: output.isHidden ? 28 : 123, width: width, height: 37)
    }
}
