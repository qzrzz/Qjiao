import AppKit
import Combine

final class NativeFilesFindView: NSView, NSTextFieldDelegate {
    private let model: FilesFindModel
    private let search = NSTextField()
    private let replacement = NSTextField()
    private let include = NSTextField()
    private let exclude = NSTextField()
    private let replaceToggle = NativeSidebarButton()
    private let filters = NativeSidebarButton()
    private let clearQuery = NativeSidebarButton()
    private let options = [NativeSidebarButton(), NativeSidebarButton(), NativeSidebarButton()]
    private let replaceAll = NativeSidebarButton()
    private let closeResults = NativeSidebarButton()
    private let expandAll = NativeSidebarButton()
    private let divider = NSView()
    private let statusDivider = NSView()
    private let status = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let results = FilesFindResultsView()
    private var subscriptions = Set<AnyCancellable>()
    private var renderTask: Task<Void, Never>?
    private var root = ""
    private var showsStatus = false
    private var renderedReplace: Bool?
    private var renderedResultsVersion = 0
    private var resultsVersion = 1
    private var hasInitialFocus = false
    private var focusTask: Task<Void, Never>?

    var onOpenMatch: (String, Int, Int) -> Void = { _, _, _ in }
    var onInputFocusChanged: (Bool, Bool) -> Void = { _, _ in }
    override var isFlipped: Bool { true }

    init(model: FilesFindModel) {
        self.model = model
        super.init(frame: .zero)
        clipsToBounds = true
        for field in [search, replacement, include, exclude] {
            field.delegate = self
            field.font = .systemFont(ofSize: 12)
            field.isEditable = true
            field.isSelectable = true
            field.usesSingleLineMode = true
        }
        for line in [divider, statusDivider] { line.wantsLayer = true }
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        ([search, replacement, include, exclude, replaceToggle, filters, clearQuery,
          replaceAll, closeResults, expandAll, divider, statusDivider, status, spinner, results] + options).forEach(addSubview)

        replaceToggle.onInvoke = { [weak self] in self?.model.isReplaceExpanded.toggle() }
        filters.onInvoke = { [weak self] in self?.model.isFilterExpanded.toggle() }
        clearQuery.onInvoke = { [weak self] in self?.clear() }
        closeResults.onInvoke = { [weak self] in self?.clear() }
        expandAll.onInvoke = { [weak model] in
            guard let model else { return }
            model.toggleExpandAll(!model.results.allSatisfy(\.isExpanded))
        }
        replaceAll.onInvoke = { [weak self] in self?.model.replaceAllInProject() }
        replaceAll.keyEquivalent = "\r"
        replaceAll.keyEquivalentModifierMask = [.command, .option]
        for (button, path) in zip(options, [\SearchOptions.isCaseSensitive, \.isMatchWholeWord, \.isUseRegex]) {
            button.onInvoke = { [weak self] in
                guard let self else { return }
                self.model.options[keyPath: path].toggle()
                self.submitSearch()
            }
        }
        results.onOpen = { [weak self] in self?.open($0) }
        results.onExpand = { [weak self] in self?.model.toggleFileExpand($0) }
        results.onReplace = { [weak self] entry in
            if let match = entry.match { self?.model.replaceMatch(in: entry.file, match: match) }
            else { self?.model.replaceAllInFile(entry.file) }
        }
        results.onDismiss = { [weak self] entry in
            if let match = entry.match { self?.model.dismissMatch(in: entry.file, match: match) }
        }
        localize()
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(root next: String) {
        guard root != next else { return }
        root = next
        if window != nil {
            model.attach(to: root)
            render()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        subscriptions.removeAll()
        focusTask?.cancel()
        renderTask?.cancel()
        renderTask = nil
        guard window != nil else {
            hasInitialFocus = false
            return
        }
        model.objectWillChange.sink { [weak self] in self?.scheduleRender() }.store(in: &subscriptions)
        model.$results.dropFirst().sink { [weak self] _ in self?.resultsVersion += 1 }.store(in: &subscriptions)
        model.$focusSearchTrigger.dropFirst().sink { [weak self] _ in self?.scheduleFocus() }.store(in: &subscriptions)
        L10n.shared.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, window != nil else { return }
                localize()
                render()
            }
        }.store(in: &subscriptions)
        resultsVersion += 1
        model.attach(to: root)
        render()
        if !hasInitialFocus {
            hasInitialFocus = true
            scheduleFocus()
        }
    }

    func disconnect() {
        focusTask?.cancel()
        renderTask?.cancel()
        renderTask = nil
        subscriptions.removeAll()
        onInputFocusChanged(false, false)
        onInputFocusChanged = { _, _ in }
        onOpenMatch = { _, _, _ in }
    }

    private func scheduleFocus() {
        focusTask?.cancel()
        focusTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
            guard let self, let window, !isHiddenOrHasHiddenAncestor else { return }
            window.makeFirstResponder(search)
            reportFocus()
        }
    }

    private func scheduleRender() {
        guard renderTask == nil else { return }
        renderTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            guard let self else { return }
            renderTask = nil
            render()
        }
    }

    private func localize() {
        for (field, title) in [(search, "Search"), (replacement, "Replace"), (include, "files to include"), (exclude, "files to exclude")] {
            field.placeholderString = L10n.t(title)
            field.setAccessibilityLabel(field.placeholderString)
        }
        replaceAll.configure("line.3.crossed.swirl.arrow.triangle.forward", label: L10n.t("Replace All (⌥⌘Enter)"))
        clearQuery.configure("xmark.circle.fill", label: L10n.t("Clear Search Results"))
        closeResults.configure("clear", label: L10n.t("Clear Search Results"))
    }

    private func render() {
        set(search, to: model.options.query)
        set(replacement, to: model.options.replaceText)
        set(include, to: model.options.includePattern)
        set(exclude, to: model.options.excludePattern)
        let expanded = model.isReplaceExpanded
        let filtering = model.isFilterExpanded
        if (!expanded && focusedField() === replacement) || (!filtering && (focusedField() === include || focusedField() === exclude)) {
            window?.makeFirstResponder(search)
        }
        replacement.isHidden = !expanded
        replaceAll.isHidden = !expanded
        include.isHidden = !filtering
        exclude.isHidden = !filtering
        replaceToggle.configure(expanded ? "chevron.down" : "chevron.right", label: L10n.t("Toggle Replace"))
        let detail = L10n.t(filtering ? "Hide Details" : "files to include/exclude")
        filters.configure("ellipsis", label: detail, text: detail)
        for (button, values) in zip(options, [("Aa", "Match Case", model.options.isCaseSensitive),
                                               ("ab", "Match Whole Word", model.options.isMatchWholeWord),
                                               (".*", "Use Regular Expression", model.options.isUseRegex)]) {
            button.configure("", label: L10n.t(values.1), active: values.2, text: values.0)
            button.setAccessibilitySelected(values.2)
        }
        let canReplace = expanded && !model.isSearching
        replaceAll.isEnabled = canReplace && !model.results.isEmpty
        if model.isSearching { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        clearQuery.isHidden = model.isSearching || model.options.query.isEmpty
        showsStatus = !model.statusMessage.isEmpty || !model.results.isEmpty
        status.stringValue = model.statusMessage
        status.toolTip = model.statusMessage
        closeResults.isHidden = !showsStatus
        statusDivider.isHidden = !showsStatus
        status.isHidden = !showsStatus
        expandAll.isHidden = !showsStatus
        expandAll.isEnabled = !model.results.isEmpty
        expandAll.configure(model.results.allSatisfy(\.isExpanded) ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                            label: L10n.t("Collapse / Expand All"))
        if renderedResultsVersion != resultsVersion || renderedReplace != canReplace {
            results.display(model.results, canReplace: canReplace)
            renderedResultsVersion = resultsVersion
            renderedReplace = canReplace
        }
        needsLayout = true
    }

    private func set(_ field: NSTextField, to value: String) {
        guard field.currentEditor() == nil, field.stringValue != value else { return }
        field.stringValue = value
    }

    private func clear() {
        model.clear()
        search.currentEditor()?.string = ""
        replacement.currentEditor()?.string = ""
        render()
    }

    private func focusedField() -> NSTextField? {
        [search, replacement, include, exclude].first { field in
            field === window?.firstResponder || (field.currentEditor() != nil && field.currentEditor() === window?.firstResponder)
        }
    }

    private func reportFocus() {
        let field = focusedField()
        onInputFocusChanged(field === search, field != nil)
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        let field = notification.object as? NSTextField
        onInputFocusChanged(field === search, field != nil)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.reportFocus() }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        let value = field.currentEditor()?.string ?? field.stringValue
        switch field {
        case search: model.options.query = value
        case replacement: model.options.replaceText = value
        case include: model.options.includePattern = value
        case exclude: model.options.excludePattern = value
        default: break
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: control))
        if control === replacement { model.replaceAllInProject() } else { submitSearch() }
        return true
    }

    private func submitSearch() { model.performSearch(rootPath: root) }

    private func open(_ entry: FilesFindResultsView.Entry) {
        guard let current = model.results.first(where: { $0.path == entry.file.path }) else { return }
        if let match = entry.match, !current.matches.contains(where: { $0.id == match.id }) { return }
        let match = entry.match ?? current.matches.first
        onOpenMatch(current.path, match?.lineNumber ?? 1, match?.column ?? 0)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for line in [divider, statusDivider] { line.layer?.backgroundColor = Theme.divider.cgColor }
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        updateColors()
        let width = bounds.width
        let right = width - 8
        let lead: CGFloat = 31
        let optionWidth: CGFloat = 22
        var x = right - optionWidth * CGFloat(options.count)
        for button in options {
            button.frame = NSRect(x: x, y: 7, width: optionWidth, height: 22)
            x += optionWidth
        }
        let queryEnd = right - optionWidth * CGFloat(options.count) - 20
        search.frame = NSRect(x: lead, y: 7, width: max(0, queryEnd - lead), height: 22)
        for view in [clearQuery, spinner] { view.frame = NSRect(x: queryEnd + 1, y: 8, width: 19, height: 20) }
        replaceToggle.frame = NSRect(x: 8, y: 7, width: 20, height: 22)
        var y: CGFloat = 34
        if !replacement.isHidden {
            replacement.frame = NSRect(x: lead, y: y, width: max(0, right - 24 - lead), height: 22)
            replaceAll.frame = NSRect(x: right - 22, y: y, width: 22, height: 22)
            y += 27
        }
        filters.frame = NSRect(x: lead, y: y, width: max(0, min(right - lead, filters.intrinsicContentSize.width + 12)), height: 19)
        y += 23
        if !include.isHidden {
            for field in [include, exclude] {
                field.frame = NSRect(x: lead, y: y, width: max(0, right - lead), height: 21)
                y += 25
            }
        }
        divider.frame = NSRect(x: 0, y: y, width: width, height: 1)
        y += 1
        if showsStatus {
            status.frame = NSRect(x: 9, y: y + 4, width: max(0, right - 53), height: 17)
            expandAll.frame = NSRect(x: right - 42, y: y + 2, width: 21, height: 21)
            closeResults.frame = NSRect(x: right - 21, y: y + 2, width: 21, height: 21)
            y += 25
            statusDivider.frame = NSRect(x: 0, y: y, width: width, height: 1)
            y += 1
        }
        results.frame = NSRect(x: 0, y: y, width: width, height: max(0, bounds.height - y))
    }
}
