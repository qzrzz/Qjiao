import AppKit
import Combine
import UniformTypeIdentifiers

final class NativeProjectIconPicker: NSView, NSTextFieldDelegate {
    private enum Source: String, CaseIterable {
        case preset = "Preset"
        case symbols = "SF Symbols"
        case emoji = "Emoji"
        case file = "Select File"
    }

    private static let panelSize = NSSize(width: 600, height: 550)
    private let project: Project
    private let draft: ProjectIconFileDraft
    private let aiStore = LocalAIIconTaskStore.shared
    private let heading = NSGlassEffectView()
    private let headingContents = NSView()
    private let currentPreview = NativeProjectIconPreview()
    private let headingTitle = NSTextField(labelWithString: "")
    private let headingDetail = NSTextField(labelWithString: "")
    private let ai = NSButton()
    private let clear = NSButton()
    private let spinner = NSProgressIndicator()
    private let sources = NSSegmentedControl()
    private let library = IconPickerRegion()
    private let emojiPanel = IconPickerRegion()
    private let filePanel = ProjectIconFilePanel()
    private let search = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "")
    private let grid = ProjectIconGrid()
    private let categories = IconPickerCategoryList()
    private let symbolName = NSTextField()
    private let symbolPreview = NativeProjectIconPreview()
    private let useSymbol = NSButton()
    private let emojiDescription = NSTextField(wrappingLabelWithString: "")
    private let emojiField = NSTextField()
    private let emojiPreview = NativeProjectIconPreview()
    private let useEmoji = NSButton()
    private let browseEmoji = NSButton()
    private let cancel = NSButton()
    private var source: Source
    private var presetGroup: PresetIconGroup = .brands
    private var symbolCategory: SFSymbolCategory = .suggested
    private var presetQuery = ""
    private var symbolQuery = ""
    private var searchTask: Task<Void, Never>?
    private var loadSymbols: Task<Void, Never>?
    private var observations: Set<AnyCancellable> = []
    private var shouldDismissAfterAI = false
    private var appliedByAI = false
    private var onDismiss: () -> Void = {}
    override var isFlipped: Bool { true }

    init(project: Project) {
        self.project = project
        draft = ProjectIconFileDraft(icon: project.icon)
        switch project.icon {
        case .sfSymbol: source = .symbols
        case .emoji: source = .emoji
        case .file: source = .file
        default: source = .preset
        }
        super.init(frame: NSRect(origin: .zero, size: Self.panelSize))
        if case .preset(.material) = project.icon { presetGroup = .material }
        if case .sfSymbol(let name) = project.icon {
            symbolName.stringValue = name
            if !SFSymbolCatalog.suggestedNames.contains(name) {
                symbolCategory = SFSymbolCategory.assignmentOrder.first { $0.matches(name) } ?? .other
            }
        }
        if case .emoji(let value) = project.icon { emojiField.stringValue = value }
        configure()
        localize()
        updateSource()
        refreshHeader(aiStore.state(for: project.id))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func present(for project: Project, in parent: NSWindow) {
        guard parent.attachedSheet == nil else { return }
        let picker = NativeProjectIconPicker(project: project)
        let sheet = NSWindow(contentRect: picker.frame, styleMask: [.titled], backing: .buffered, defer: false)
        sheet.title = L10n.t("Project Icon")
        sheet.titleVisibility = .hidden
        sheet.titlebarAppearsTransparent = true
        sheet.isReleasedWhenClosed = false
        sheet.contentView = picker
        picker.onDismiss = { [weak sheet] in
            guard let sheet else { return }
            sheet.sheetParent?.endSheet(sheet)
        }
        parent.beginSheet(sheet) { [weak sheet] _ in sheet?.orderOut(nil) }
    }

    private func configure() {
        heading.cornerRadius = 14
        heading.contentView = headingContents
        headingContents.autoresizingMask = [.width, .height]
        headingTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        headingDetail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        headingDetail.lineBreakMode = .byTruncatingTail
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        [currentPreview, headingTitle, headingDetail, spinner, clear, ai].forEach(headingContents.addSubview)
        sources.segmentCount = Source.allCases.count
        sources.trackingMode = .selectOne
        sources.segmentStyle = .automatic
        sources.target = self
        sources.action = #selector(selectSource)
        [heading, sources, library, emojiPanel, filePanel, cancel].forEach(addSubview)
        search.sendsSearchStringImmediately = true
        for field in [search, symbolName, emojiField] {
            field.delegate = self
        }
        for label in [count, empty, emojiDescription] {
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            label.textColor = .secondaryLabelColor
        }
        empty.alignment = .center
        [categories, grid, search, count, empty, symbolName, symbolPreview, useSymbol].forEach(library.addSubview)
        [emojiDescription, emojiField, emojiPreview, useEmoji, browseEmoji].forEach(emojiPanel.addSubview)
        filePanel.connect(draft: draft) { [weak self] in
            guard let self, let icon = draft.commit(for: project) else { return }
            apply(icon)
        }
        grid.onChoose = { [weak self] in self?.apply($0) }
        categories.onChoose = { [weak self] index in self?.chooseCategory(at: index) }
        connect(ai, #selector(toggleAI))
        connect(clear, #selector(clearIcon))
        connect(useSymbol, #selector(applySymbol))
        connect(useEmoji, #selector(applyEmoji))
        connect(browseEmoji, #selector(openCharacterViewer))
        connect(cancel, #selector(dismissPicker))
        cancel.keyEquivalent = "\u{1b}"
    }

    private func connect(_ button: NSButton, _ action: Selector) {
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observations.removeAll()
        guard window != nil else {
            searchTask?.cancel()
            loadSymbols?.cancel()
            loadSymbols = nil
            return
        }
        let id = project.id
        aiStore.$states.map { $0[id] ?? LocalAIIconTaskState() }
            .removeDuplicates().sink { [weak self] in self?.refreshHeader($0) }.store(in: &observations)
        project.$icon.dropFirst().sink { [weak self] icon in
            guard let self else { return }
            if shouldDismissAfterAI { appliedByAI = true }
            Task { @MainActor [weak self] in
                guard let self, window != nil, project.icon == icon else { return }
                refreshHeader(aiStore.state(for: id))
                if source == .preset || source == .symbols { refreshResults(resetScroll: false) }
            }
        }.store(in: &observations)
        L10n.shared.$language.dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.localize()
                self?.refreshLibrary(resetScroll: false)
            }
        }.store(in: &observations)
        if source == .symbols { loadSymbolCatalog() }
    }

    private func localize() {
        headingTitle.stringValue = L10n.t("Project Icon")
        clear.title = L10n.t("Clear")
        cancel.title = L10n.t("Cancel")
        browseEmoji.title = L10n.t("Browse All Emoji & Symbols…")
        emojiDescription.stringValue = L10n.t("Use the macOS Character Viewer to browse and search every Emoji and symbol.")
        symbolName.placeholderString = L10n.t("SF Symbol name")
        symbolName.setAccessibilityLabel(symbolName.placeholderString)
        emojiField.placeholderString = L10n.t("Emoji")
        emojiField.setAccessibilityLabel(emojiField.placeholderString)
        for button in [useSymbol, useEmoji] { button.title = L10n.t("Use") }
        for (index, mode) in Source.allCases.enumerated() { sources.setLabel(L10n.t(mode.rawValue), forSegment: index) }
        sources.setAccessibilityLabel(L10n.t("Icon type"))
        filePanel.localize()
        refreshHeader(aiStore.state(for: project.id))
    }

    private func refreshHeader(_ state: LocalAIIconTaskState) {
        currentPreview.configure(project.icon, size: 32, tint: Theme.cursor)
        if state.isRunning {
            spinner.startAnimation(nil)
            headingDetail.stringValue = state.providerLabel.map { L10n.format("Selecting with %@…", $0) } ?? L10n.t("AI selecting icon…")
            headingDetail.textColor = Theme.cursor
        } else {
            spinner.stopAnimation(nil)
            headingDetail.stringValue = state.lastError ?? project.name
            headingDetail.textColor = state.lastError == nil ? .secondaryLabelColor : .systemRed
        }
        headingDetail.toolTip = headingDetail.stringValue
        ai.title = L10n.t(state.isRunning ? "Cancel" : "AI Select")
        ai.toolTip = L10n.t(LocalAI.isEnabled ? "Use the configured AI provider to pick an icon (runs in background)" :
                            "Configure an AI provider in Settings → AI")
        ai.isEnabled = state.isRunning || LocalAI.isEnabled
        clear.isEnabled = !state.isRunning
        clear.isHidden = project.icon == nil
        needsLayout = true
        if shouldDismissAfterAI && !state.isRunning {
            shouldDismissAfterAI = false
            if appliedByAI && state.lastError == nil { dismissPicker() }
        }
    }

    @objc private func selectSource() {
        guard Source.allCases.indices.contains(sources.selectedSegment) else { return }
        let next = Source.allCases[sources.selectedSegment]
        guard next != source else { return }
        window?.makeFirstResponder(sources)
        source = next
        updateSource()
    }

    private func updateSource() {
        sources.selectedSegment = Source.allCases.firstIndex(of: source) ?? 0
        searchTask?.cancel()
        library.isHidden = source != .preset && source != .symbols
        emojiPanel.isHidden = source != .emoji
        filePanel.isHidden = source != .file
        for view in [symbolName, symbolPreview, useSymbol] { view.isHidden = source != .symbols }
        useSymbol.keyEquivalent = source == .symbols ? "\r" : ""
        useEmoji.keyEquivalent = source == .emoji ? "\r" : ""
        filePanel.isActive = source == .file
        if !library.isHidden {
            search.stringValue = source == .preset ? presetQuery : symbolQuery
            refreshLibrary(resetScroll: true)
        } else {
            grid.display([], selected: nil, resetScroll: true)
        }
        if source == .symbols, window != nil { loadSymbolCatalog() }
        refreshFieldPreviews()
        needsLayout = true
    }

    private func loadSymbolCatalog() {
        guard loadSymbols == nil, !SFSymbolCatalog.shared.isLoaded else { return }
        loadSymbols = Task { [weak self] in
            await SFSymbolCatalog.shared.loadCatalogIfNeeded()
            guard !Task.isCancelled, let self else { return }
            loadSymbols = nil
            if source == .symbols { refreshLibrary(resetScroll: false) }
        }
    }

    private func refreshLibrary(resetScroll: Bool) {
        guard !library.isHidden else { return }
        if source == .preset {
            let groups = PresetIconGroup.allCases
            categories.display(groups.map { .init(title: L10n.t($0.title), symbol: $0.systemImage, count: nil) },
                               selected: groups.firstIndex(of: presetGroup) ?? 0)
            search.placeholderString = L10n.format("Search %@", L10n.t(presetGroup.title))
        } else {
            let all = SFSymbolCategory.allCases
            categories.display(all.map { .init(title: L10n.t($0.title), symbol: $0.systemImage, count: SFSymbolCatalog.shared.count(in: $0)) },
                               selected: all.firstIndex(of: symbolCategory) ?? 0)
            search.placeholderString = L10n.t("Search SF Symbols")
        }
        search.setAccessibilityLabel(search.placeholderString)
        refreshResults(resetScroll: resetScroll)
    }

    private func refreshResults(resetScroll: Bool) {
        let choices: [ProjectIconChoice]
        let title: String
        let total: Int
        let query: String
        if source == .preset {
            query = presetQuery
            title = L10n.t(presetGroup.title)
            total = ProjectPresetItemCatalog.items(in: presetGroup).count
            choices = ProjectPresetItemCatalog.filter(query, in: presetGroup).map { .init(icon: .preset($0.preset), label: $0.label) }
        } else {
            query = symbolQuery
            title = L10n.t(symbolCategory.title)
            total = SFSymbolCatalog.shared.count(in: symbolCategory)
            choices = SFSymbolCatalog.shared.filter(query, in: symbolCategory).map { .init(icon: .sfSymbol($0), label: $0) }
        }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            count.stringValue = L10n.format("%lld in %@", Int64(choices.count), title)
        } else {
            count.stringValue = L10n.format("%lld of %lld in %@", Int64(choices.count), Int64(total), title)
        }
        empty.stringValue = L10n.t("No icons")
        empty.isHidden = !choices.isEmpty
        grid.display(choices, selected: project.icon, resetScroll: resetScroll)
    }

    private func chooseCategory(at index: Int) {
        if source == .preset { presetGroup = PresetIconGroup.allCases[index] }
        else { symbolCategory = SFSymbolCategory.allCases[index] }
        searchTask?.cancel()
        refreshLibrary(resetScroll: true)
    }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSSearchField === search {
            guard source == .preset || source == .symbols else { return }
            if source == .preset { presetQuery = search.stringValue } else { symbolQuery = search.stringValue }
            searchTask?.cancel()
            searchTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                self?.refreshResults(resetScroll: true)
            }
        } else { refreshFieldPreviews() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if control === symbolName { applySymbol(); return true }
        if control === emojiField { applyEmoji(); return true }
        return false
    }

    private func refreshFieldPreviews() {
        let name = symbolName.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let emoji = emojiField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        useSymbol.isEnabled = !name.isEmpty
        useEmoji.isEnabled = !emoji.isEmpty
        symbolPreview.configure(.sfSymbol(name.isEmpty ? "questionmark" : name), size: 24, tint: .labelColor)
        emojiPreview.configure(.emoji(emoji.isEmpty ? "😀" : emoji), size: 31, tint: .labelColor)
    }

    @objc private func applySymbol() {
        let value = (symbolName.currentEditor()?.string ?? symbolName.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { apply(.sfSymbol(value)) }
    }

    @objc private func applyEmoji() {
        let value = (emojiField.currentEditor()?.string ?? emojiField.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { apply(.emoji(value)) }
    }

    @objc private func openCharacterViewer() {
        window?.makeFirstResponder(emojiField)
        NSApp.orderFrontCharacterPalette(nil)
    }

    @objc private func toggleAI() {
        if aiStore.isRunning(project.id) {
            shouldDismissAfterAI = false
            aiStore.cancel(project.id)
        } else if LocalAI.isEnabled {
            aiStore.clearError(project.id)
            appliedByAI = false
            shouldDismissAfterAI = true
            aiStore.start(for: project)
        }
    }

    @objc private func clearIcon() { apply(nil) }
    @objc private func dismissPicker() { onDismiss() }
    override func cancelOperation(_ sender: Any?) { dismissPicker() }

    private func apply(_ icon: ProjectIcon?) {
        shouldDismissAfterAI = false
        if aiStore.isRunning(project.id) { aiStore.cancel(project.id) }
        if case .file = project.icon {
            if case .file = icon {} else { ProjectIconFileStore.removeManagedIcons(for: project.id) }
        }
        project.icon = icon
        dismissPicker()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if source == .file, event.charactersIgnoringModifiers?.lowercased() == "v", flags == .command {
            draft.paste()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func layout() {
        super.layout()
        let w = bounds.width - 36
        heading.frame = NSRect(x: 18, y: 12, width: w, height: 56)
        headingContents.frame = heading.bounds
        currentPreview.frame = NSRect(x: 12, y: 8, width: 40, height: 40)
        headingTitle.frame = NSRect(x: 60, y: 29, width: max(0, w - 270), height: 19)
        headingDetail.frame = NSRect(x: 60, y: 11, width: max(0, w - 270), height: 17)
        ai.frame = NSRect(x: w - 116, y: 15, width: 102, height: 26)
        clear.frame = NSRect(x: w - 203, y: 15, width: 80, height: 26)
        spinner.frame = NSRect(x: 31, y: 5, width: 15, height: 15)
        sources.frame = NSRect(x: (bounds.width - 400) / 2, y: 81, width: 400, height: 27)
        let panel = NSRect(x: 18, y: 120, width: w, height: max(0, bounds.height - 171))
        for view in [library, emojiPanel, filePanel] { view.frame = panel }
        cancel.frame = NSRect(x: bounds.width - 114, y: bounds.height - 41, width: 96, height: 26)
        layoutLibrary(width: w, height: panel.height)
        emojiDescription.frame = NSRect(x: 0, y: 0, width: w, height: 35)
        emojiField.frame = NSRect(x: 0, y: 46, width: w - 108, height: 26)
        useEmoji.frame = NSRect(x: w - 101, y: 46, width: 101, height: 26)
        emojiPreview.frame = NSRect(x: 0, y: 88, width: 48, height: 48)
        browseEmoji.frame = NSRect(x: 60, y: 99, width: 286, height: 26)
    }

    private func layoutLibrary(width: CGFloat, height: CGFloat) {
        let top: CGFloat = source == .symbols ? 36 : 0
        let x: CGFloat = 152
        symbolPreview.frame = NSRect(x: 0, y: 0, width: 29, height: 26)
        symbolName.frame = NSRect(x: 34, y: 0, width: width - 142, height: 26)
        useSymbol.frame = NSRect(x: width - 101, y: 0, width: 101, height: 26)
        categories.frame = NSRect(x: 0, y: top, width: 142, height: max(0, height - top))
        search.frame = NSRect(x: x, y: top, width: width - x, height: 24)
        count.frame = NSRect(x: x + 2, y: top + 29, width: width - x - 2, height: 18)
        grid.frame = NSRect(x: x, y: top + 50, width: width - x, height: max(0, height - top - 50))
        empty.frame = NSRect(x: x, y: top + 60, width: width - x, height: 24)
    }
}

final class IconPickerRegion: NSView {
    override var isFlipped: Bool { true }
}

private final class IconPickerCategoryList: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    struct Row {
        let title: String
        let symbol: String
        let count: Int?
    }

    private let table = NSTableView()
    private let column = NSTableColumn(identifier: .init("category"))
    private var rows: [Row] = []
    private var updating = false
    var onChoose: (Int) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 25
        table.style = .sourceList
        table.backgroundColor = .clear
        table.delegate = self
        table.dataSource = self
        documentView = table
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        column.width = contentSize.width
    }

    func display(_ rows: [Row], selected: Int) {
        let selectionChanged = table.selectedRow != selected
        self.rows = rows
        updating = true
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
        if selectionChanged { table.scrollRowToVisible(selected) }
        updating = false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updating, rows.indices.contains(table.selectedRow) else { return }
        onChoose(table.selectedRow)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("categoryCell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? IconPickerCategoryCell ?? IconPickerCategoryCell()
        cell.identifier = id
        let item = rows[row]
        cell.update(title: item.title, symbol: item.symbol, count: item.count)
        return cell
    }
}

private final class IconPickerCategoryCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let count = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingTail
        count.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        icon.contentTintColor = .secondaryLabelColor
        [icon, label, count].forEach(addSubview)
        textField = label
        imageView = icon
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(title: String, symbol: String, count total: Int?) {
        label.stringValue = title
        toolTip = title
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        count.stringValue = total.map(String.init) ?? ""
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = count.stringValue.isEmpty ? 0 : count.intrinsicContentSize.width + 5
        icon.frame = NSRect(x: 2, y: bounds.midY - 8, width: 16, height: 16)
        label.frame = NSRect(x: 23, y: bounds.midY - 8, width: max(0, bounds.width - 26 - width), height: 16)
        count.frame = NSRect(x: bounds.width - width - 3, y: bounds.midY - 7, width: width, height: 14)
    }
}
