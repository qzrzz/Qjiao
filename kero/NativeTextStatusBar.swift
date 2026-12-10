import AppKit
import Combine

/// 源码底栏直接订阅文件状态；逐字输入不经过工作区的 SwiftUI 布局。
final class NativeTextStatusBar: NSView {
    let save = HexToolbarActionButton()
    private let size = NSTextField(labelWithString: "")
    private let selection = NSTextField(labelWithString: "")
    private let language = NSTextField(labelWithString: "")
    let wrap = HexToolbarActionButton()
    let run = HexToolbarActionButton()
    private let more = HexToolbarActionButton()
    private let error = NSImageView()
    private let spinner = NSProgressIndicator()
    private var formatterButtons: [HexToolbarActionButton] = []
    private(set) var formatters: [EditorFormatter] = []
    private(set) var formattingID: String?
    private(set) var formatterError: String?
    private let file: FileTab
    private var detectedPath: String?
    private var detectionGeneration = 0
    private var active = false
    var onFocused: () -> Void = {}
    var showsWrap = true
    var readWrap: (() -> Bool)?
    var writeWrap: ((Bool) -> Void)?
    var accessoryControls: [HexToolbarActionButton] = [] {
        didSet {
            for control in oldValue where !accessoryControls.contains(where: { $0 === control }) {
                if control.superview === self { control.removeFromSuperview() }
            }
            for control in accessoryControls where control.superview !== self { addSubview(control) }
            needsLayout = true
        }
    }
    private var wrapEnabled: Bool { readWrap?() ?? AppSettings.shared.wrapLines }
    var onWrapChanged: () -> Void = {}

    init(file: FileTab) {
        self.file = file
        super.init(frame: .zero)
        wantsLayer = true
        for label in [size, selection, language] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.usesSingleLineMode = true
            label.lineBreakMode = .byTruncatingTail
        }
        save.imagePosition = .imageLeading
        save.onInvoke = { [weak self] in
            guard let self, active else { return }
            onFocused()
            NativeFileSaveMenu.make(file: file).popUp(positioning: nil, at: NSPoint(x: 10, y: bounds.height), in: self)
        }
        wrap.image = NSImage(systemSymbolName: "text.line.3.summary", accessibilityDescription: nil)
        wrap.onInvoke = { [weak self] in self?.toggleWrap() }
        run.onInvoke = { [weak self] in self?.runFile() }
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        more.onInvoke = { [weak self] in
            guard let self, active else { return }
            onFocused()
            makeOverflowMenu().popUp(positioning: nil, at: NSPoint(x: more.frame.minX, y: bounds.height), in: self)
        }
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        error.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        error.contentTintColor = .systemOrange
        for child in [save, size, selection, language, wrap, run, more, error, spinner] { addSubview(child) }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setActive(_ active: Bool) {
        self.active = active
        if active { detectFormattersIfNeeded() }
    }
    func refresh() {
        let settings = AppSettings.shared
        save.title = L10n.t(file.isDirty ? "Unsaved" : (settings.isAutoSaveEnabled ? "Auto Saved" : "Saved"))
        save.image = NSImage(systemSymbolName: file.isDirty ? "circle" : "checkmark.circle", accessibilityDescription: nil)
        save.toolTip = L10n.t(file.isDirty ? "Unsaved Changes" : (settings.isAutoSaveEnabled ? "Auto Saved" : "Saved to Disk"))
        save.setAccessibilityLabel(save.title)
        size.stringValue = file.editorFileSize
        size.toolTip = L10n.t("File Size")
        selection.stringValue = file.selectionSummary ?? ""
        selection.toolTip = L10n.t("Selection Summary")
        language.stringValue = L10n.t(file.languageLabel)
        language.toolTip = L10n.t("Language Mode")
        wrap.contentTintColor = wrapEnabled ? Theme.accent : .secondaryLabelColor
        wrap.toolTip = L10n.t(wrapEnabled ? "Disable Line Wrapping" : "Enable Line Wrapping") + " (⌥Z)"
        wrap.setAccessibilityLabel(L10n.t("Toggle line wrapping"))
        let running = ScriptRunner.shared.isRunning(filePath: file.path)
        run.image = NSImage(systemSymbolName: running ? "stop.fill" : "play.fill", accessibilityDescription: nil)
        run.contentTintColor = running ? .systemRed : Theme.accent
        run.toolTip = L10n.t(running ? "Stop Execution" : "Run File (Split Bottom)") + (running ? "" : " (⌥R)")
        run.setAccessibilityLabel(L10n.t(running ? "Stop Execution" : "Run File (Split Bottom)"))
        more.toolTip = L10n.t("More")
        more.setAccessibilityLabel(more.toolTip)
        error.isHidden = formatterError == nil
        error.toolTip = formatterError.map { L10n.format("Formatting Error: %@", $0) }
        error.setAccessibilityLabel(formatterError.map { L10n.format("Formatting failed: %@", $0) })
        for (index, formatter) in formatters.enumerated() {
            let button = formatterButtons[index]
            button.title = formatter.title
            button.contentTintColor = Theme.accent
            button.image = formatter.id == formattingID ? NSImage(size: NSSize(width: 12, height: 12)) : NSImage(systemSymbolName: formatter.systemImage, accessibilityDescription: nil)
            button.isEnabled = formattingID == nil
            button.toolTip = index == 0 ? L10n.format("Format Document (%@)", formatter.title) + " (⌥⌘P)" : L10n.t("Format Document")
            button.setAccessibilityLabel(button.toolTip)
        }
        if formattingID == nil { spinner.stopAnimation(nil) } else { spinner.startAnimation(nil) }
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.035).cgColor
        if active { detectFormattersIfNeeded() }
        needsLayout = true
    }
    private func detectFormattersIfNeeded() {
        guard detectedPath != file.path else { return }
        detectedPath = file.path
        if !formatters.isEmpty { installFormatters([]) }
        detectionGeneration += 1
        let generation = detectionGeneration
        let path = file.path
        Task { @MainActor [weak self] in
            let result = await Task.detached { EditorFormatter.detectAll(for: path) }.value
            guard let self, generation == detectionGeneration, file.path == path else { return }
            installFormatters(result)
        }
    }
    /// 保持按钮与格式化器一一对应；项目路径变化后替换整组冻结的动作。
    func installFormatters(_ formatters: [EditorFormatter]) {
        for button in formatterButtons { button.removeFromSuperview() }
        self.formatters = formatters
        let path = file.path
        formatterButtons = formatters.map { formatter in
            let button = HexToolbarActionButton()
            button.imagePosition = .imageLeading
            button.contentTintColor = Theme.accent
            button.onInvoke = { [weak self] in
                guard let self, file.path == path else { return }
                format(with: formatter)
            }
            addSubview(button)
            return button
        }
        refresh()
    }
    func formatFirst() { if let formatter = formatters.first { format(with: formatter) } }
    private func format(with formatter: EditorFormatter) {
        guard active, formattingID == nil, formatters.contains(where: { $0.id == formatter.id }) else { return }
        onFocused()
        if file.isDirty { file.save() }
        guard !file.isDirty else {
            formatterError = file.saveError ?? L10n.t("Save the file before formatting it.")
            refresh()
            return
        }
        formattingID = formatter.id
        formatterError = nil
        refresh()
        let path = file.path
        let revision = file.textRevision
        Task { @MainActor [weak self] in
            let result = await Task.detached { formatter.format(path) }.value
            guard let self else { return }
            formattingID = nil
            if file.path == path {
                if result.succeeded {
                    // 格式化期间的新输入必须保留，不能被完成回调重载覆盖。
                    if file.textRevision == revision && !file.isDirty { file.reloadFromDisk() }
                    else { file.hasExternalConflict = true }
                } else { formatterError = result.errorMessage }
            }
            refresh()
        }
    }
    private func toggleWrap() {
        guard active, showsWrap else { return }
        onFocused()
        if let writeWrap { writeWrap(!wrapEnabled) }
        else { AppSettings.shared.wrapLines.toggle() }
        onWrapChanged()
        refresh()
    }
    private func runFile() {
        guard active, ScriptRunner.shared.canRun(filePath: file.path) else { return }
        onFocused()
        if ScriptRunner.shared.isRunning(filePath: file.path) {
            ScriptRunner.shared.stop(filePath: file.path)
        } else {
            if file.isDirty { file.save() }
            guard !file.isDirty else { return }
            do { try ScriptRunner.shared.runInSplitPane(filePath: file.path) }
            catch { NSAlert(error: error).runModal() }
        }
        refresh()
    }
    func makeOverflowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let path = file.path
        if showsWrap {
            menu.addItem(NativeMenuAction.item(title: L10n.t("Toggle line wrapping"), checked: wrapEnabled) { [weak self] in
                guard let self, file.path == path else { return }
                toggleWrap()
            })
        }
        if ScriptRunner.shared.canRun(filePath: file.path) {
            menu.addItem(NativeMenuAction.item(title: L10n.t(ScriptRunner.shared.isRunning(filePath: file.path) ? "Stop Execution" : "Run File (Split Bottom)")) { [weak self] in
                guard let self, file.path == path else { return }; runFile()
            })
        }
        for formatter in formatters {
            let item = NativeMenuAction.item(title: L10n.format("Format Document (%@)", formatter.title)) { [weak self] in
                guard let self, file.path == path else { return }; format(with: formatter)
            }
            item.isEnabled = formattingID == nil
            menu.addItem(item)
        }
        return menu
    }
    override func layout() {
        super.layout()
        let compact = bounds.width < 420
        var x = max(0, bounds.width - 10)
        func place(_ view: NSView, width: CGFloat, gap: CGFloat = 8) {
            let available = min(width, max(0, x - 10))
            x -= available
            view.frame = NSRect(x: x, y: (bounds.height - 20) / 2, width: available, height: 20)
            x -= gap
        }
        for control in accessoryControls.reversed() { place(control, width: 20, gap: 5) }
        more.isHidden = !compact
        if compact { place(more, width: 20) }
        if !error.isHidden { place(error, width: 14) }
        for button in formatterButtons.reversed() {
            button.isHidden = compact
            if !compact { place(button, width: button.fittingSize.width + 4) }
        }
        run.isHidden = compact || !ScriptRunner.shared.canRun(filePath: file.path)
        if !run.isHidden { place(run, width: 18) }
        language.isHidden = compact
        if !compact { place(language, width: min(90, language.fittingSize.width)) }
        wrap.isHidden = compact || !showsWrap
        if !compact { place(wrap, width: 18) }
        let saveWidth = min(max(0, x - 10), save.fittingSize.width + 6)
        save.frame = NSRect(x: 10, y: (bounds.height - 20) / 2, width: saveWidth, height: 20)
        let sizeWidth = min(size.fittingSize.width, max(0, x - save.frame.maxX - 18))
        size.frame = NSRect(x: save.frame.maxX + 9, y: 4, width: sizeWidth, height: 16)
        let selectionWidth = min(selection.fittingSize.width, max(0, x - size.frame.maxX - 18))
        selection.frame = NSRect(x: max(size.frame.maxX + 9, x - selectionWidth), y: 4, width: selectionWidth, height: 16)
        spinner.isHidden = compact || formattingID == nil
        if let index = formatters.firstIndex(where: { $0.id == formattingID }) {
            spinner.frame = NSRect(x: formatterButtons[index].frame.minX + 2, y: (bounds.height - 12) / 2, width: 12, height: 12)
        }
    }
}
