import AppKit

/// 原生文件状态栏供十六进制 pane 使用，保存菜单继续调用同一文件模型。
final class NativeHexStatusBar: NSView {
    private let save = HexToolbarActionButton()
    private let size = NSTextField(labelWithString: "")
    private let selection = NSTextField(labelWithString: "")
    private let kind = NSTextField(labelWithString: "")
    private let jump = HexToolbarActionButton()
    private let divider = NSBox()
    private let file: FileTab
    var onFocused: () -> Void = {}
    init(file: FileTab) {
        self.file = file
        super.init(frame: .zero)
        wantsLayer = true
        save.imagePosition = .imageLeading
        save.onInvoke = { [weak self] in guard let self else { return }; onFocused(); showSaveMenu() }
        jump.image = NSImage(systemSymbolName: "location", accessibilityDescription: nil)
        jump.onInvoke = { [weak self] in guard let self else { return }; onFocused(); file.presentHexJumpDialog() }
        divider.boxType = .separator
        for label in [size, selection, kind] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.usesSingleLineMode = true
            label.lineBreakMode = .byTruncatingTail
        }
        for child in [save, size, selection, kind, divider, jump] { addSubview(child) }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func refresh() {
        let title = file.isDirty ? "Unsaved" : (AppSettings.shared.isAutoSaveEnabled ? "Auto Saved" : "Saved")
        save.title = L10n.t(title)
        save.image = NSImage(systemSymbolName: file.isDirty ? "circle" : "checkmark.circle", accessibilityDescription: nil)
        save.toolTip = L10n.t(file.isDirty ? "Unsaved Changes" : (AppSettings.shared.isAutoSaveEnabled ? "Auto Saved" : "Saved to Disk"))
        save.setAccessibilityLabel(save.title)
        size.stringValue = file.editorFileSize
        size.toolTip = L10n.t("File Size")
        selection.stringValue = file.hexSelectionSummary ?? ""
        selection.toolTip = L10n.t("Selection Summary")
        kind.stringValue = L10n.t("Hex")
        kind.toolTip = L10n.t("Hex Editor")
        jump.toolTip = L10n.t("Jump to Offset")
        jump.setAccessibilityLabel(jump.toolTip)
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.035).cgColor
        needsLayout = true
    }
    override func layout() {
        super.layout()
        var x = bounds.width - 10
        jump.frame = NSRect(x: max(0, x - 18), y: (bounds.height - 18) / 2, width: 18, height: 18)
        x = jump.frame.minX - 7
        divider.frame = NSRect(x: max(0, x), y: (bounds.height - 12) / 2, width: 1, height: 12)
        x -= 7 + kind.fittingSize.width
        kind.frame = NSRect(x: max(0, x), y: 4, width: kind.fittingSize.width, height: 16)
        let saveWidth = min(max(0, x - 25), save.fittingSize.width + 6)
        save.frame = NSRect(x: 10, y: (bounds.height - 20) / 2, width: saveWidth, height: 20)
        let sizeWidth = min(size.fittingSize.width, max(0, x - save.frame.maxX - 18))
        size.frame = NSRect(x: save.frame.maxX + 9, y: 4, width: sizeWidth, height: 16)
        let selectionWidth = min(selection.fittingSize.width, max(0, x - size.frame.maxX - 18))
        selection.frame = NSRect(x: max(size.frame.maxX + 9, x - selectionWidth - 9), y: 4, width: selectionWidth, height: 16)
    }
    func makeSaveMenu() -> NSMenu {
        NativeFileSaveMenu.make(file: file)
    }
    private func showSaveMenu() { makeSaveMenu().popUp(positioning: nil, at: NSPoint(x: 10, y: bounds.height), in: self) }
}

/// 冲突和错误信息保持在编辑器上方，按钮仍走模型的重载 / 保留操作。
final class NativeFileNoticeView: NSView {
    private let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)!)
    private let label = NSTextField(labelWithString: "")
    private let reload = HexToolbarActionButton()
    private let keep = HexToolbarActionButton()
    private let file: FileTab
    var onFocused: () -> Void = {}
    private var conflict = false
    init(file: FileTab) {
        self.file = file
        super.init(frame: .zero)
        wantsLayer = true
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingTail
        icon.contentTintColor = .systemOrange
        reload.onInvoke = { [weak self] in guard let self else { return }; onFocused(); file.resolveConflictWithReload() }
        keep.onInvoke = { [weak self] in guard let self else { return }; onFocused(); file.dismissExternalConflict() }
        for child in [icon, label, reload, keep] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(conflict: Bool, error: String? = nil) {
        self.conflict = conflict
        label.stringValue = conflict ? L10n.t("File modified externally") : L10n.format("Could not save: %@", error ?? "")
        label.toolTip = label.stringValue
        label.textColor = conflict ? Theme.foreground : .systemOrange
        reload.title = L10n.t("Reload")
        keep.title = L10n.t("Keep Local")
        reload.setAccessibilityLabel(reload.title)
        keep.setAccessibilityLabel(keep.title)
        reload.isHidden = !conflict
        keep.isHidden = !conflict
        layer?.backgroundColor = (conflict ? NSColor.systemOrange.withAlphaComponent(0.12) : NSColor.labelColor.withAlphaComponent(0.04)).cgColor
        needsLayout = true
    }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 10, y: (bounds.height - 12) / 2, width: 12, height: 12)
        var right = bounds.width - 10
        if conflict {
            for button in [keep, reload] {
                let width = button.fittingSize.width + 10
                button.frame = NSRect(x: max(28, right - width), y: (bounds.height - 22) / 2, width: width, height: 22)
                right = button.frame.minX - 8
            }
        }
        label.frame = NSRect(x: 28, y: (bounds.height - 16) / 2, width: max(0, right - 28), height: 16)
    }
}


/// 文本与十六进制状态栏共用同一保存菜单，避免行为分歧。
enum NativeFileSaveMenu {
    static func make(file: FileTab) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let save = NativeMenuAction.item(title: L10n.t("Save Now")) { [weak file] in file?.save() }
        save.isEnabled = file.isDirty
        save.keyEquivalent = "s"
        save.keyEquivalentModifierMask = .command
        menu.addItem(save)
        menu.addItem(NativeMenuAction.item(title: L10n.t("Auto Save"), checked: AppSettings.shared.isAutoSaveEnabled) {
            let settings = AppSettings.shared
            settings.setAutoSaveEnabled(!settings.isAutoSaveEnabled)
        })
        return menu
    }
}
