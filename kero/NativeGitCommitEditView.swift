import AppKit
import Combine

final class NativeGitCommitEditView: NSView, NSTextFieldDelegate {
    struct Target: Sendable {
        let repoRoot: String
        let hash: String
        let shortHash: String
        let branch: String?
        let headOID: String?

        var isHead: Bool { hash == headOID }
    }

    private enum Change {
        case message(String)
        case author(name: String, email: String)
    }

    private let target: Target
    private let onSaved: () -> Void
    private let glass = NSGlassEffectView()
    private let header = NSView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let hashLabel = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let mode = NSSegmentedControl()
    private let subjectLabel = NSTextField(labelWithString: "")
    private let subject = NSTextField()
    private let descriptionLabel = NSTextField(labelWithString: "")
    private let messageBody = NativeGitMessageEditor()
    private let nameLabel = NSTextField(labelWithString: "")
    private let name = NSTextField()
    private let emailLabel = NSTextField(labelWithString: "")
    private let email = NSTextField()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let save = NSButton()
    private let cancel = NSButton()
    private var loadTask: Task<Void, Never>?
    private var localization: AnyCancellable?
    private var isLoading = true
    private var isLoaded = false
    private var isSaving = false
    private var error: String?
    override var isFlipped: Bool { true }

    init(target: Target, onSaved: @escaping () -> Void) {
        self.target = target
        self.onSaved = onSaved
        super.init(frame: NSRect(x: 0, y: 0, width: 460, height: 375))
        configure()
        localize()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func present(in parent: NSWindow, target: Target, onSaved: @escaping () -> Void) {
        guard parent.attachedSheet == nil, !target.repoRoot.isEmpty else { return }
        let view = NativeGitCommitEditView(target: target, onSaved: onSaved)
        let sheet = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        sheet.title = L10n.t("Edit Commit")
        sheet.titleVisibility = .hidden
        sheet.titlebarAppearsTransparent = true
        sheet.isReleasedWhenClosed = false
        sheet.contentView = view
        parent.beginSheet(sheet) { [weak sheet] _ in sheet?.orderOut(nil) }
    }

    private func configure() {
        glass.cornerRadius = 12
        glass.contentView = header
        header.autoresizingMask = [.width, .height]
        icon.image = NSImage(systemSymbolName: "pencil.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 21, weight: .regular))
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        hashLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        hashLabel.stringValue = target.isHead ? "\(target.shortHash)  HEAD" : target.shortHash
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        [title, hashLabel, subtitle, icon].forEach(header.addSubview)

        for label in [subjectLabel, descriptionLabel, nameLabel, emailLabel, status] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
        }
        for field in [subject, name, email] {
            field.font = .systemFont(ofSize: 13)
            field.delegate = self
        }
        messageBody.borderType = .bezelBorder
        messageBody.editor.onCommit = { [weak self] in self?.saveChanges() }
        mode.segmentCount = 2
        mode.selectedSegment = 0
        mode.trackingMode = .selectOne
        mode.target = self
        mode.action = #selector(selectEditorMode)
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        connect(save, action: #selector(saveChanges))
        connect(cancel, action: #selector(close))
        save.keyEquivalent = "\r"
        save.keyEquivalentModifierMask = [.command]
        cancel.keyEquivalent = "\u{1b}"
        [glass, mode, subjectLabel, subject, descriptionLabel, messageBody, nameLabel, name, emailLabel, email,
         status, progress, save, cancel].forEach(addSubview)
        refreshColors()
    }

    private func connect(_ button: NSButton, action: Selector) {
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            loadTask?.cancel()
            loadTask = nil
            localization = nil
            return
        }
        localization = L10n.shared.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in
                self?.localize()
                self?.refresh()
            }
        }
        if isLoading { loadDetails() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        glass.tintColor = (dark ? NSColor.black : .white).withAlphaComponent(0.06)
        icon.contentTintColor = Theme.cursor
        hashLabel.textColor = Theme.cursor
        save.bezelColor = Theme.cursor
    }

    private func localize() {
        title.stringValue = L10n.t("Edit Commit")
        subtitle.stringValue = L10n.t("Modify commit message or author info")
        subjectLabel.stringValue = L10n.t("Subject")
        descriptionLabel.stringValue = L10n.t("Description (Optional)")
        nameLabel.stringValue = L10n.t("Author Name")
        emailLabel.stringValue = L10n.t("Author Email")
        subject.setAccessibilityLabel(subjectLabel.stringValue)
        messageBody.editor.setAccessibilityLabel(descriptionLabel.stringValue)
        name.setAccessibilityLabel(nameLabel.stringValue)
        email.setAccessibilityLabel(emailLabel.stringValue)
        mode.setLabel(L10n.t("Commit Message"), forSegment: 0)
        mode.setLabel(L10n.t("Author Info"), forSegment: 1)
        cancel.title = L10n.t("Cancel")
        save.title = L10n.t("Save Changes")
    }

    private func loadDetails() {
        let target = target
        loadTask = Task { @MainActor [weak self] in
            let details = await GitCommitEditor.getCommitDetails(in: target.repoRoot, commitHash: target.hash)
            guard !Task.isCancelled, let self, window != nil else { return }
            isLoading = false
            loadTask = nil
            if let details, details.hash == target.hash {
                subject.stringValue = details.subject
                messageBody.update(text: details.body, placeholder: "")
                name.stringValue = details.authorName
                email.stringValue = details.authorEmail
                isLoaded = true
            } else {
                error = L10n.t("Could not load the selected commit.")
            }
            refresh()
            if isLoaded { window?.makeFirstResponder(subject) }
        }
    }

    private func text(_ field: NSTextField) -> String {
        (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func pendingChange() -> Change? {
        if mode.selectedSegment == 0 {
            let title = text(subject)
            guard !title.isEmpty else { return nil }
            let body = messageBody.editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return .message(body.isEmpty ? title : "\(title)\n\n\(body)")
        }
        let author = text(name)
        let address = text(email)
        guard !author.isEmpty, !address.isEmpty else { return nil }
        return .author(name: author, email: address)
    }

    private func refresh() {
        let editable = isLoaded && !isSaving
        let showingAuthor = mode.selectedSegment == 1
        for view in [subjectLabel, subject, descriptionLabel, messageBody] { view.isHidden = !isLoaded || showingAuthor }
        for view in [nameLabel, name, emailLabel, email] { view.isHidden = !isLoaded || !showingAuthor }
        mode.isEnabled = editable
        for field in [subject, name, email] { field.isEditable = editable }
        messageBody.editor.isEditable = editable
        save.isEnabled = editable && pendingChange() != nil
        cancel.isEnabled = !isSaving
        status.stringValue = error ?? (isLoading ? L10n.t("Loading commit details…") : isSaving ? L10n.t("Saving changes…") : "")
        status.textColor = error == nil ? .secondaryLabelColor : .systemRed
        if isLoading || isSaving { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }

    @objc private func selectEditorMode() {
        refresh()
        window?.makeFirstResponder(mode.selectedSegment == 1 ? name : subject)
    }

    func controlTextDidChange(_ notification: Notification) {
        save.isEnabled = isLoaded && !isSaving && pendingChange() != nil
    }

    @objc private func saveChanges() {
        guard isLoaded, !isSaving, let change = pendingChange(), !messageBody.editor.hasMarkedText(),
              ![subject, name, email].contains(where: { ($0.currentEditor() as? NSTextView)?.hasMarkedText() == true }) else { return }
        isSaving = true
        error = nil
        refresh()
        let target = target
        Task { @MainActor [weak self] in
            let valid = await GitCommitEditor.isCurrent(repoRoot: target.repoRoot, branch: target.branch,
                                                        headOID: target.headOID)
            guard let self else { return }
            guard valid, window?.sheetParent != nil else {
                isSaving = false
                error = L10n.t("Branch or HEAD changed before the Git action could run. Review the current changes and try again.")
                refresh()
                return
            }
            let result: GitCommitEditor.EditResult
            switch change {
            case .message(let text):
                result = await GitCommitEditor.rewordCommit(in: target.repoRoot, commitHash: target.hash,
                                                            newMessage: text, isHead: target.isHead)
            case .author(let name, let email):
                result = await GitCommitEditor.updateAuthor(in: target.repoRoot, commitHash: target.hash,
                                                            authorName: name, authorEmail: email, isHead: target.isHead)
            }
            isSaving = false
            if result.success {
                onSaved()
                close()
            } else {
                error = result.errorMessage ?? L10n.t("Operation failed")
                refresh()
            }
        }
    }

    @objc private func close() {
        guard !isSaving, let sheet = window else { return }
        sheet.sheetParent?.endSheet(sheet)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func layout() {
        super.layout()
        let w = bounds.width - 32
        glass.frame = NSRect(x: 16, y: 12, width: w, height: 52)
        header.frame = glass.bounds
        icon.frame = NSRect(x: 11, y: 14, width: 25, height: 25)
        title.frame = NSRect(x: 44, y: 26, width: w - 180, height: 17)
        hashLabel.frame = NSRect(x: w - 123, y: 26, width: 113, height: 17)
        subtitle.frame = NSRect(x: 44, y: 8, width: w - 54, height: 16)
        mode.frame = NSRect(x: 16, y: 78, width: w, height: 26)
        subjectLabel.frame = NSRect(x: 16, y: 120, width: w, height: 16)
        subject.frame = NSRect(x: 16, y: 140, width: w, height: 24)
        descriptionLabel.frame = NSRect(x: 16, y: 178, width: w, height: 16)
        messageBody.frame = NSRect(x: 16, y: 197, width: w, height: 96)
        nameLabel.frame = subjectLabel.frame
        name.frame = subject.frame
        emailLabel.frame = descriptionLabel.frame
        email.frame = NSRect(x: 16, y: 197, width: w, height: 24)
        status.frame = NSRect(x: 41, y: 299, width: w - 25, height: 34)
        progress.frame = NSRect(x: 17, y: 299, width: 18, height: 18)
        cancel.frame = NSRect(x: 16, y: bounds.height - 38, width: 104, height: 26)
        save.frame = NSRect(x: bounds.width - 151, y: bounds.height - 38, width: 135, height: 26)
    }
}
