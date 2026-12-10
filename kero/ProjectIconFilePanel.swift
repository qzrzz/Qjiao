import AppKit

final class ProjectIconFilePanel: NSView {
    private let instructions = NSTextField(wrappingLabelWithString: "")
    private let card = IconPickerRegion()
    private let preview = NativeProjectIconPreview()
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let chooseFile = NSButton()
    private let pasteImage = NSButton()
    private let trim = NSButton()
    private let discard = NSButton()
    private let apply = NSButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private weak var draft: ProjectIconFileDraft?
    private var onApply: () -> Void = {}
    private var highlightsDrop = false
    var isActive = false {
        didSet { apply.keyEquivalent = isActive ? "\r" : "" }
    }
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        card.layer?.borderWidth = 1
        [instructions, card, status, apply].forEach(addSubview)
        [preview, name, detail, chooseFile, pasteImage, trim, discard, spinner].forEach(card.addSubview)
        name.font = .systemFont(ofSize: 14, weight: .semibold)
        name.lineBreakMode = .byTruncatingMiddle
        detail.lineBreakMode = .byTruncatingMiddle
        [instructions, detail, status].forEach {
            $0.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            $0.textColor = .secondaryLabelColor
        }
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        connect(chooseFile, #selector(choose))
        connect(pasteImage, #selector(paste))
        connect(trim, #selector(trimImage))
        connect(discard, #selector(clearSelection))
        connect(apply, #selector(applyIcon))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func connect(draft: ProjectIconFileDraft, onApply: @escaping () -> Void) {
        self.draft = draft
        self.onApply = onApply
        draft.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    func localize() {
        instructions.stringValue = L10n.t("Choose an image file (PNG, JPEG, SVG, ICNS, WebP) as the project icon. The file is copied to your Qjiao config folder.")
        pasteImage.title = L10n.t("Paste Image")
        trim.title = L10n.t("Trim Transparent Pixels")
        discard.title = L10n.t("Clear Selection")
        apply.title = L10n.t("Apply File Icon")
        refresh()
    }

    private func connect(_ button: NSButton, _ action: Selector) {
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
    }

    private func refresh() {
        guard let draft else { return }
        let selection = draft.selection
        preview.configure(selection.map { .file($0.path) } ?? .sfSymbol("photo"), size: 72, tint: .secondaryLabelColor)
        name.stringValue = selection?.lastPathComponent ?? L10n.t("Drop an image here")
        name.toolTip = selection?.lastPathComponent
        detail.stringValue = selection == nil ? L10n.t("PNG, JPEG, SVG, ICNS, WebP") : L10n.t("Click “Apply File Icon” to save changes")
        chooseFile.title = L10n.t(selection == nil ? "Choose File…" : "Choose Different…")
        trim.isHidden = selection == nil
        discard.isHidden = selection == nil
        for button in [chooseFile, pasteImage, trim, discard] { button.isEnabled = !draft.isTrimming }
        apply.isEnabled = selection != nil && !draft.isTrimming
        if draft.isTrimming { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        status.stringValue = draft.error ?? draft.message ?? ""
        status.textColor = draft.error == nil ? .systemGreen : .systemRed
        updateCard()
    }

    @objc private func choose() {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ProjectIconFileDraft.contentTypes
        panel.message = L10n.t("Choose an image for the project icon")
        panel.prompt = L10n.t("Select")
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.draft?.choose(url) }
        }
    }

    @objc private func paste() { draft?.paste() }
    @objc private func trimImage() { draft?.trim() }
    @objc private func clearSelection() { draft?.clear() }
    @objc private func applyIcon() { onApply() }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let accepted = draft?.isTrimming == false && ProjectIconFileDraft.fileURL(on: sender.draggingPasteboard).map(ProjectIconFileDraft.isImageFile) == true
        if highlightsDrop != accepted {
            highlightsDrop = accepted
            updateCard()
        }
        return accepted ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        highlightsDrop = false
        updateCard()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { draggingExited(sender) }
        guard let draft, !draft.isTrimming, let url = ProjectIconFileDraft.fileURL(on: sender.draggingPasteboard) else { return false }
        draft.choose(url)
        return draft.error == nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateCard()
    }

    private func updateCard() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            card.layer?.borderColor = (highlightsDrop ? Theme.cursor : NSColor.separatorColor).cgColor
            let color = highlightsDrop ? Theme.cursor.withAlphaComponent(0.10) : NSColor.labelColor.withAlphaComponent(0.04)
            card.layer?.backgroundColor = color.cgColor
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        instructions.frame = NSRect(x: 0, y: 0, width: width, height: 46)
        card.frame = NSRect(x: 0, y: 54, width: width, height: 163)
        preview.frame = NSRect(x: 14, y: 12, width: 80, height: 80)
        name.frame = NSRect(x: 108, y: 28, width: width - 124, height: 20)
        detail.frame = NSRect(x: 108, y: 55, width: width - 124, height: 20)
        chooseFile.frame = NSRect(x: 13, y: 116, width: 133, height: 27)
        pasteImage.frame = NSRect(x: 151, y: 116, width: 103, height: 27)
        trim.frame = NSRect(x: 259, y: 116, width: 178, height: 27)
        discard.frame = NSRect(x: 442, y: 116, width: 109, height: 27)
        spinner.frame = NSRect(x: 13, y: 97, width: 15, height: 15)
        status.frame = NSRect(x: 0, y: 230, width: width, height: 48)
        apply.frame = NSRect(x: width - 155, y: max(283, bounds.height - 35), width: 155, height: 28)
    }
}
