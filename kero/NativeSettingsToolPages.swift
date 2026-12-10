//
//  NativeSettingsToolPages.swift
//  kero
//
//  设置窗口 Editor / Project / Files / Git / About 五个原生 AppKit 分页。
//

import AppKit
import Foundation
import UniformTypeIdentifiers

// MARK: - Editor Page

@MainActor
final class NativeEditorSettingsPage: NSView, NSTextFieldDelegate {
    private let stack = NSStackView()
    private let settings = AppSettings.shared

    private let lightThemeBtn = SettingsMenuTriggerButton()
    private let darkThemeBtn = SettingsMenuTriggerButton()
    private var wrapToggle: SettingsToggleControl!
    private var statusBarToggle: SettingsToggleControl!
    private var markdownPopup: SettingsPopUpControl<MarkdownEditorMode>!
    private var autoSavePopup: SettingsPopUpControl<FileAutoSaveMode>!
    private let delayField = NSTextField()
    private var delayRow: SettingsRowView!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        rebuildAll()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func rebuildAll() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        // 1. Color Theme
        let colorCard = SettingsSectionCardView(title: L10n.t("Color Theme"))
        lightThemeBtn.menuProvider = { [weak self] in
            self?.buildEditorThemeMenu(dark: false) ?? NSMenu()
        }
        darkThemeBtn.menuProvider = { [weak self] in
            self?.buildEditorThemeMenu(dark: true) ?? NSMenu()
        }
        colorCard.setRows([
            SettingsRowView(title: L10n.t("Light colors"), trailing: lightThemeBtn),
            SettingsRowView(title: L10n.t("Dark colors"), trailing: darkThemeBtn),
        ])
        addCard(colorCard)

        // 2. Text Editing
        let editingCard = SettingsSectionCardView(title: L10n.t("Text Editing"))
        wrapToggle = SettingsToggleControl(isOn: settings.wrapLines) { [weak self] on in
            self?.settings.wrapLines = on
        }
        statusBarToggle = SettingsToggleControl(isOn: settings.showEditorStatusBar) { [weak self] on in
            self?.settings.showEditorStatusBar = on
        }
        markdownPopup = SettingsPopUpControl<MarkdownEditorMode>(
            entries: MarkdownEditorMode.allCases.map { .item(title: $0.title, value: $0) },
            selected: currentMarkdownMode
        ) { mode in
            UserDefaults.standard.set(mode.rawValue, forKey: "markdownEditorMode")
        }
        autoSavePopup = SettingsPopUpControl<FileAutoSaveMode>(
            entries: FileAutoSaveMode.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.fileAutoSave
        ) { [weak self] mode in
            self?.settings.fileAutoSave = mode
        }

        delayField.bezelStyle = .roundedBezel
        delayField.alignment = .right
        delayField.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        delayField.delegate = self
        delayField.translatesAutoresizingMaskIntoConstraints = false
        delayField.widthAnchor.constraint(equalToConstant: 72).isActive = true

        let msLabel = NSTextField(labelWithString: L10n.t("ms"))
        msLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        msLabel.textColor = .secondaryLabelColor
        let delayTrailing = NSStackView(views: [delayField, msLabel])
        delayTrailing.orientation = .horizontal
        delayTrailing.alignment = .centerY
        delayTrailing.spacing = 6

        delayRow = SettingsRowView(
            title: L10n.t("Auto Save Delay"),
            description: L10n.t("Delay in milliseconds after the last edit. Used only when Auto Save is afterDelay."),
            trailing: delayTrailing
        )

        editingCard.setRows([
            SettingsRowView(title: L10n.t("Wrap lines to editor width"), trailing: wrapToggle.switchControl),
            SettingsRowView(title: L10n.t("Show editor status bar"), trailing: statusBarToggle.switchControl),
            SettingsRowView(
                title: L10n.t("Markdown editor"),
                description: L10n.t("Default editing mode for Markdown files."),
                trailing: markdownPopup.button
            ),
            SettingsRowView(
                title: L10n.t("Auto Save"),
                description: L10n.t("Automatically save files with unsaved changes."),
                trailing: autoSavePopup.button
            ),
            delayRow,
        ])
        addCard(editingCard)

        syncState()
    }

    func syncState() {
        updateThemeButton(lightThemeBtn, selection: settings.editorThemeLight, dark: false)
        updateThemeButton(darkThemeBtn, selection: settings.editorThemeDark, dark: true)

        wrapToggle.update(isOn: settings.wrapLines)
        statusBarToggle.update(isOn: settings.showEditorStatusBar)
        markdownPopup.setEntries(
            MarkdownEditorMode.allCases.map { .item(title: $0.title, value: $0) },
            selected: currentMarkdownMode
        )
        autoSavePopup.setEntries(
            FileAutoSaveMode.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.fileAutoSave
        )
        delayRow.isHidden = settings.fileAutoSave != .afterDelay
        if delayField.currentEditor() == nil {
            delayField.stringValue = String(settings.fileAutoSaveDelay)
        }
        (delayRow.superview?.superview?.superview as? SettingsSectionCardView)?.refreshVisibleDividers()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitDelayField()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitDelayField()
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }

    private func commitDelayField() {
        let digits = delayField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Int(digits) {
            settings.fileAutoSaveDelay = value
        }
        delayField.stringValue = String(settings.fileAutoSaveDelay)
    }

    private var currentMarkdownMode: MarkdownEditorMode {
        UserDefaults.standard.string(forKey: "markdownEditorMode")
            .flatMap(MarkdownEditorMode.init(rawValue:)) ?? .wysiwyg
    }

    private func updateThemeButton(_ button: SettingsMenuTriggerButton, selection: String, dark: Bool) {
        let label = selection.isEmpty
            ? L10n.t("Default")
            : VSCodeEditorTheme.definition(named: selection)?.title ?? selection
        let def = Theme.definition(named: selection) ?? Theme.globalDefinition(dark: dark)
        button.update(title: label, image: ThemePreviewImageRenderer.image(for: [def]))
    }

    private func buildEditorThemeMenu(dark: Bool) -> NSMenu {
        let menu = NSMenu()
        let selection = dark ? settings.editorThemeDark : settings.editorThemeLight
        let apply: (String) -> Void = { [weak self] value in
            guard let self else { return }
            if dark {
                self.settings.editorThemeDark = value
            } else {
                self.settings.editorThemeLight = value
            }
        }
        menu.addItem(SettingsMenuBuilder.item(
            title: L10n.t("Default"),
            image: ThemePreviewImageRenderer.image(for: [Theme.globalDefinition(dark: dark)]),
            checked: selection.isEmpty
        ) {
            apply("")
        })
        menu.addItem(.separator())
        SettingsMenuBuilder.addSection(title: L10n.t("VS Code"), to: menu)
        for theme in VSCodeEditorTheme.all(dark: dark) {
            menu.addItem(SettingsMenuBuilder.item(title: theme.title, checked: selection == theme.id) {
                apply(theme.id)
            })
        }
        return menu
    }

    private func addCard(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}

// MARK: - Project Page

/// 自动折行流式排布胶囊视图。
@MainActor
private final class SettingsFlowLayoutView: NSView {
    var spacing: CGFloat = 6
    private var chips: [NSView] = []
    private var lastLayoutWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    func setChips(_ views: [NSView]) {
        for v in chips { v.removeFromSuperview() }
        chips = views
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = true
            addSubview(v)
        }
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        _ = arrange(width: width > 10 ? width : 400, applyFrames: true)
        if abs(width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = width
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        let width = bounds.width > 10 ? bounds.width : 400
        let height = arrange(width: width, applyFrames: false)
        return NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    private func arrange(width: CGFloat, applyFrames: Bool) -> CGFloat {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for chip in chips {
            let size = chip.fittingSize
            if x + size.width > width && x > 0 {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            if applyFrames {
                chip.frame = NSRect(origin: NSPoint(x: x, y: y), size: size)
            }
            lineHeight = max(lineHeight, size.height)
            x += size.width + spacing
        }
        return chips.isEmpty ? 0 : y + lineHeight
    }
}

/// 添加 CLI 命令胶囊框（自带输入变化显示 Add 按钮与回车提交）。
@MainActor
private final class AddCLIChipView: NSView, NSTextFieldDelegate {
    private let field = NSTextField()
    private let addButton: NSButton
    private let onAdd: (String) -> Void

    init(onAdd: @escaping (String) -> Void) {
        self.onAdd = onAdd
        self.addButton = NSButton(title: L10n.t("Add"), target: nil, action: nil)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.borderWidth = 0.5

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let plusIcon = NSImageView(image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil)!)
        plusIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        plusIcon.contentTintColor = .controlAccentColor
        stack.addArrangedSubview(plusIcon)

        field.placeholderString = L10n.t("Add…")
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 80).isActive = true
        stack.addArrangedSubview(field)

        addButton.bezelStyle = .regularSquare
        addButton.isBordered = false
        addButton.font = .systemFont(ofSize: 10, weight: .semibold)
        addButton.contentTintColor = .controlAccentColor
        addButton.target = self
        addButton.action = #selector(submitTapped)
        addButton.isHidden = true
        stack.addArrangedSubview(addButton)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
        ])
        updateSurface()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSurface()
    }

    private func updateSurface() {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor
        layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.3).cgColor
    }

    func controlTextDidChange(_ obj: Notification) {
        addButton.isHidden = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        (superview as? SettingsFlowLayoutView)?.needsLayout = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() {
            submitTapped()
            return true
        }
        return false
    }

    @objc private func submitTapped() {
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAdd(trimmed)
        field.stringValue = ""
        addButton.isHidden = true
    }
}

@MainActor
final class NativeProjectSettingsPage: NSView {
    private let stack = NSStackView()
    private let settings = AppSettings.shared
    private var pmPopup: SettingsPopUpControl<PackageManagerCommand>!
    private let editorsListStack = NSStackView()
    private let cliFlowView = SettingsFlowLayoutView()
    private var renderedEditors: [String] = []
    private var renderedCLIs: [String] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        rebuildAll()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func rebuildAll() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        renderedEditors = []
        renderedCLIs = []

        // 1. Package Manager
        let pmCard = SettingsSectionCardView(title: L10n.t("Package Manager"))
        pmPopup = SettingsPopUpControl<PackageManagerCommand>(
            entries: PackageManagerCommand.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.packageManagerCommand
        ) { [weak self] cmd in
            self?.settings.packageManagerCommand = cmd
        }
        pmPopup.button.controlSize = .small
        pmCard.setRows([
            SettingsRowView(
                title: L10n.t("Package manager"),
                description: L10n.t("Used for package scripts launched from the Info panel."),
                trailing: pmPopup.button
            )
        ])
        addCard(pmCard)

        // 2. External Tools
        let toolsCard = SettingsSectionCardView(title: L10n.t("External Tools"))

        let introLabel = NSTextField(wrappingLabelWithString: L10n.t("Applications and CLIs available for quick open"))
        introLabel.font = .systemFont(ofSize: 12.5)
        introLabel.textColor = .secondaryLabelColor

        // 2a. Code Editors
        let editorsContainer = NSStackView()
        editorsContainer.orientation = .vertical
        editorsContainer.alignment = .leading
        editorsContainer.spacing = 8
        let editorsHeader = NSStackView()
        editorsHeader.orientation = .horizontal
        editorsHeader.alignment = .centerY
        let editorsTitle = NSTextField(labelWithString: L10n.t("Code Editor Application"))
        editorsTitle.font = .systemFont(ofSize: 13, weight: .medium)
        let editorSpacer = NSView()
        editorSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let selectAppBtn = NSButton(title: L10n.t("Select Application..."), target: self, action: #selector(selectCustomEditorApp))
        selectAppBtn.bezelStyle = .rounded
        selectAppBtn.controlSize = .small
        editorsHeader.addArrangedSubview(editorsTitle)
        editorsHeader.addArrangedSubview(editorSpacer)
        editorsHeader.addArrangedSubview(selectAppBtn)
        editorsContainer.addArrangedSubview(editorsHeader)
        editorsHeader.widthAnchor.constraint(equalTo: editorsContainer.widthAnchor).isActive = true

        editorsListStack.orientation = .vertical
        editorsListStack.alignment = .leading
        editorsListStack.spacing = 4
        editorsContainer.addArrangedSubview(editorsListStack)
        editorsListStack.widthAnchor.constraint(equalTo: editorsContainer.widthAnchor).isActive = true

        // 2b. CLI Tools
        let cliContainer = NSStackView()
        cliContainer.orientation = .vertical
        cliContainer.alignment = .leading
        cliContainer.spacing = 8
        let cliTitle = NSTextField(labelWithString: L10n.t("CLI"))
        cliTitle.font = .systemFont(ofSize: 13, weight: .medium)
        cliContainer.addArrangedSubview(cliTitle)
        cliFlowView.translatesAutoresizingMaskIntoConstraints = false
        cliContainer.addArrangedSubview(cliFlowView)
        cliFlowView.widthAnchor.constraint(equalTo: cliContainer.widthAnchor).isActive = true

        toolsCard.setRows([
            SettingsRowView(customContent: introLabel),
            SettingsRowView(customContent: editorsContainer),
            SettingsRowView(customContent: cliContainer),
        ])
        addCard(toolsCard)

        syncState()
    }

    func syncState() {
        pmPopup.setEntries(
            PackageManagerCommand.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.packageManagerCommand
        )
        if renderedEditors != settings.customCodeEditorPaths || editorsListStack.arrangedSubviews.isEmpty {
            renderedEditors = settings.customCodeEditorPaths
            rebuildEditorsList()
        }
        if renderedCLIs != settings.customCLITools || cliFlowView.subviews.isEmpty {
            renderedCLIs = settings.customCLITools
            rebuildCLIChips()
        }
    }

    private func rebuildEditorsList() {
        for v in editorsListStack.arrangedSubviews {
            editorsListStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        if renderedEditors.isEmpty {
            let emptyLabel = NSTextField(labelWithString: L10n.t("Empty"))
            emptyLabel.font = .systemFont(ofSize: 12)
            emptyLabel.textColor = .tertiaryLabelColor
            editorsListStack.addArrangedSubview(emptyLabel)
            return
        }
        for (idx, path) in renderedEditors.enumerated() {
            let url = URL(fileURLWithPath: path)
            let rawIcon = NSWorkspace.shared.icon(forFile: path)
            let iconView = NSImageView(image: rawIcon.resizedHighQuality(to: NSSize(width: 16, height: 16)))
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 16),
                iconView.heightAnchor.constraint(equalToConstant: 16),
            ])

            let nameLabel = NSTextField(labelWithString: url.deletingPathExtension().lastPathComponent)
            nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
            nameLabel.setContentHuggingPriority(.required, for: .horizontal)

            let pathLabel = NSTextField(labelWithString: path)
            pathLabel.font = .systemFont(ofSize: 11)
            pathLabel.textColor = .tertiaryLabelColor
            pathLabel.lineBreakMode = .byTruncatingMiddle
            pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

            let removeBtn = NSButton(title: L10n.t("Remove"), target: nil, action: nil)
            removeBtn.bezelStyle = .regularSquare
            removeBtn.isBordered = false
            removeBtn.font = .systemFont(ofSize: 11)
            removeBtn.contentTintColor = NSColor.systemRed.withAlphaComponent(0.85)
            let trampoline = removeBtn.bindSettingsAction { [weak self] in
                self?.removeCustomEditor(path: path)
            }
            removeBtn.target = trampoline
            removeBtn.action = #selector(SettingsActionTrampoline.invoke)
            removeBtn.setContentHuggingPriority(.required, for: .horizontal)

            let row = NSStackView(views: [iconView, nameLabel, pathLabel, spacer, removeBtn])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            editorsListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: editorsListStack.widthAnchor).isActive = true

            if idx < renderedEditors.count - 1 {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                editorsListStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: editorsListStack.widthAnchor).isActive = true
            }
        }
    }

    private func rebuildCLIChips() {
        var views: [NSView] = []
        for cmd in renderedCLIs {
            views.append(makeCLIChip(cmd))
        }
        views.append(AddCLIChipView { [weak self] newCmd in
            self?.addCLITool(newCmd)
        })
        cliFlowView.setChips(views)
    }

    private func makeCLIChip(_ cmd: String) -> NSView {
        let chip = NSView()
        chip.wantsLayer = true
        chip.layer?.cornerRadius = 11
        chip.layer?.borderWidth = 0.5
        chip.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        chip.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor

        let termIcon = NSImageView(image: NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)!)
        termIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .medium)
        termIcon.contentTintColor = .secondaryLabelColor

        let label = NSTextField(labelWithString: cmd)
        label.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        label.textColor = .labelColor

        let removeBtn = NSButton()
        removeBtn.bezelStyle = .regularSquare
        removeBtn.isBordered = false
        removeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.t("Remove"))
        removeBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold)
        removeBtn.contentTintColor = .secondaryLabelColor
        removeBtn.toolTip = "Remove \(cmd)"
        let trampoline = removeBtn.bindSettingsAction { [weak self] in
            self?.removeCLITool(cmd)
        }
        removeBtn.target = trampoline
        removeBtn.action = #selector(SettingsActionTrampoline.invoke)

        let stack = NSStackView(views: [termIcon, label, removeBtn])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        chip.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: chip.topAnchor, constant: 3.5),
            stack.bottomAnchor.constraint(equalTo: chip.bottomAnchor, constant: -3.5),
            stack.leadingAnchor.constraint(equalTo: chip.leadingAnchor, constant: 7),
            stack.trailingAnchor.constraint(equalTo: chip.trailingAnchor, constant: -5),
        ])
        return chip
    }

    @objc private func selectCustomEditorApp() {
        let panel = NSOpenPanel()
        panel.title = L10n.t("Select Code Editor Application")
        panel.prompt = L10n.t("Select")
        panel.allowedContentTypes = [UTType.application, UTType.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        if panel.runModal() == .OK {
            for url in panel.urls {
                let path = url.path
                if !settings.customCodeEditorPaths.contains(path) {
                    settings.customCodeEditorPaths.append(path)
                }
            }
            CodeEditorRegistry.shared.refresh()
        }
    }

    private func removeCustomEditor(path: String) {
        settings.customCodeEditorPaths.removeAll { $0 == path }
        CodeEditorRegistry.shared.refresh()
    }

    private func addCLITool(_ cmd: String) {
        if !settings.customCLITools.contains(cmd) {
            settings.customCLITools.append(cmd)
            AIToolRegistry.shared.refresh()
        }
    }

    private func removeCLITool(_ cmd: String) {
        settings.customCLITools.removeAll { $0 == cmd }
        AIToolRegistry.shared.refresh()
    }

    private func addCard(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}

// MARK: - Files Page

@MainActor
final class NativeFilesSettingsPage: NSView {
    private let stack = NSStackView()
    private let settings = AppSettings.shared
    private let filesFontFamilies = FileTreeFont.selectableFamilies()

    private var familyPopup: SettingsPopUpControl<String>!
    private var fontSizeSlider: SettingsSliderRowControl!
    private let previewLabel = NSTextField(labelWithString: "package.json   src/   README.md   1.2 KB")
    private var fileSizeToggle: SettingsToggleControl!
    private var gitDecorToggle: SettingsToggleControl!
    private var jsPopup: SettingsPopUpControl<ScriptRunnerJSSetting>!
    private var pyPopup: SettingsPopUpControl<ScriptRunnerPythonSetting>!
    private var goPopup: SettingsPopUpControl<ScriptRunnerGoSetting>!
    private var rustPopup: SettingsPopUpControl<ScriptRunnerRustSetting>!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        rebuildAll()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func rebuildAll() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        // 1. Font
        let fontCard = SettingsSectionCardView(title: L10n.t("Font"))
        var fontEntries: [SettingsPopUpControl<String>.Entry] = [
            .item(title: "\(FileTreeFont.bundledFamily) \(L10n.t("(Bundled)"))", value: ""),
            .separator,
        ]
        fontEntries.append(contentsOf: filesFontFamilies.dropFirst().map { .item(title: $0, value: $0) })

        familyPopup = SettingsPopUpControl<String>(entries: fontEntries, selected: settings.filesFontFamily) { [weak self] fam in
            self?.settings.filesFontFamily = fam
        }
        fontSizeSlider = SettingsSliderRowControl(
            title: L10n.t("Size"),
            value: settings.filesFontSize,
            range: AppSettings.filesFontSizeRange,
            step: 1,
            valueWidth: 42,
            includeStepper: true,
            formatter: { "\(Int($0.rounded())) pt" },
            onChange: { [weak self] val in
                self?.settings.filesFontSize = val
            }
        )
        previewLabel.textColor = .secondaryLabelColor
        previewLabel.lineBreakMode = .byTruncatingTail
        fontCard.setRows([
            SettingsRowView(title: L10n.t("Family"), trailing: familyPopup.button),
            SettingsRowView(customContent: fontSizeSlider),
            SettingsRowView(customContent: previewLabel),
        ])
        addCard(fontCard)

        // 2. File Tree
        let treeCard = SettingsSectionCardView(title: L10n.t("File Tree"))
        fileSizeToggle = SettingsToggleControl(isOn: settings.displayFileSize) { [weak self] on in
            self?.settings.displayFileSize = on
        }
        gitDecorToggle = SettingsToggleControl(isOn: settings.filesGitDecorations) { [weak self] on in
            self?.settings.filesGitDecorations = on
        }
        treeCard.setRows([
            SettingsRowView(
                title: L10n.t("Display File Size"),
                description: L10n.t("Show each file’s size on the right in the Files and CWD panels."),
                trailing: fileSizeToggle.switchControl
            ),
            SettingsRowView(
                title: L10n.t("Show Git Status Decorations"),
                description: L10n.t("Color file names and show status badges in the Files and CWD panels for repository changes."),
                trailing: gitDecorToggle.switchControl
            ),
        ])
        addCard(treeCard)

        // 3. Script Runner
        let runnerCard = SettingsSectionCardView(title: L10n.t("Script Runner"))
        jsPopup = SettingsPopUpControl<ScriptRunnerJSSetting>(
            entries: ScriptRunnerJSSetting.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.scriptRunnerJS
        ) { [weak self] opt in self?.settings.scriptRunnerJS = opt }
        pyPopup = SettingsPopUpControl<ScriptRunnerPythonSetting>(
            entries: ScriptRunnerPythonSetting.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.scriptRunnerPython
        ) { [weak self] opt in self?.settings.scriptRunnerPython = opt }
        goPopup = SettingsPopUpControl<ScriptRunnerGoSetting>(
            entries: ScriptRunnerGoSetting.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.scriptRunnerGo
        ) { [weak self] opt in self?.settings.scriptRunnerGo = opt }
        rustPopup = SettingsPopUpControl<ScriptRunnerRustSetting>(
            entries: ScriptRunnerRustSetting.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.scriptRunnerRust
        ) { [weak self] opt in self?.settings.scriptRunnerRust = opt }

        runnerCard.setRows([
            SettingsRowView(title: L10n.t("JavaScript / TypeScript"), trailing: jsPopup.button),
            SettingsRowView(title: L10n.t("Python"), trailing: pyPopup.button),
            SettingsRowView(title: L10n.t("Go"), trailing: goPopup.button),
            SettingsRowView(title: L10n.t("Rust"), trailing: rustPopup.button),
        ])
        addCard(runnerCard)

        syncState()
    }

    func syncState() {
        var fontEntries: [SettingsPopUpControl<String>.Entry] = [
            .item(title: "\(FileTreeFont.bundledFamily) \(L10n.t("(Bundled)"))", value: ""),
            .separator,
        ]
        fontEntries.append(contentsOf: filesFontFamilies.dropFirst().map { .item(title: $0, value: $0) })
        familyPopup.setEntries(fontEntries, selected: settings.filesFontFamily)
        fontSizeSlider.setValue(settings.filesFontSize)
        previewLabel.font = FileTreeFont.nativeBody
        fileSizeToggle.update(isOn: settings.displayFileSize)
        gitDecorToggle.update(isOn: settings.filesGitDecorations)
        jsPopup.setEntries(ScriptRunnerJSSetting.allCases.map { .item(title: $0.displayName, value: $0) }, selected: settings.scriptRunnerJS)
        pyPopup.setEntries(ScriptRunnerPythonSetting.allCases.map { .item(title: $0.displayName, value: $0) }, selected: settings.scriptRunnerPython)
        goPopup.setEntries(ScriptRunnerGoSetting.allCases.map { .item(title: $0.displayName, value: $0) }, selected: settings.scriptRunnerGo)
        rustPopup.setEntries(ScriptRunnerRustSetting.allCases.map { .item(title: $0.displayName, value: $0) }, selected: settings.scriptRunnerRust)
    }

    private func addCard(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}

// MARK: - Git Page

@MainActor
final class NativeGitSettingsPage: NSView {
    private let stack = NSStackView()
    private let settings = AppSettings.shared
    private var modePopup: SettingsPopUpControl<GitOperationMode>!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        rebuildAll()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func rebuildAll() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let gitCard = SettingsSectionCardView(title: L10n.t("Git"))
        modePopup = SettingsPopUpControl<GitOperationMode>(
            entries: GitOperationMode.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.gitOperationMode
        ) { [weak self] mode in
            self?.settings.gitOperationMode = mode
        }
        gitCard.setRows([
            SettingsRowView(
                title: L10n.t("Operation Mode"),
                description: L10n.t("Simple mode uses a single list of changes with checkboxes for commit selection (GitHub Desktop style). Traditional mode splits changes into Staged and Unstaged (VS Code style)."),
                trailing: modePopup.button,
                alignment: .top
            )
        ])
        stack.addArrangedSubview(gitCard)
        gitCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        syncState()
    }

    func syncState() {
        modePopup.setEntries(
            GitOperationMode.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.gitOperationMode
        )
    }
}

// MARK: - About Page

@MainActor
final class NativeAboutSettingsPage: NSView {
    private let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        rebuildAll()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func rebuildAll() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        // 1. 头部应用标识卡
        let heroCard = SettingsSectionCardView()
        let heroStack = NSStackView()
        heroStack.orientation = .vertical
        heroStack.alignment = .centerX
        heroStack.spacing = 8
        heroStack.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView(image: NSApplication.shared.applicationIconImage)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 14
        iconView.layer?.masksToBounds = true
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 54),
            iconView.heightAnchor.constraint(equalToConstant: 54),
        ])

        let nameLabel = NSTextField(labelWithString: "Qjiao")
        nameLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        let taglineLabel = NSTextField(labelWithString: L10n.t("A terminal workspace for macOS"))
        taglineLabel.font = .systemFont(ofSize: 12)
        taglineLabel.textColor = .secondaryLabelColor

        heroStack.addArrangedSubview(iconView)
        heroStack.addArrangedSubview(nameLabel)
        heroStack.addArrangedSubview(taglineLabel)
        heroCard.setRows([SettingsRowView(customContent: heroStack)])
        addCard(heroCard)

        // 2. Project
        let projectCard = SettingsSectionCardView(title: L10n.t("Project"))
        projectCard.setRows([
            makeLinkRow(
                imageName: "GitHubMark",
                title: L10n.t("GitHub"),
                subtitle: "https://github.com/qzrzz/Qjiao",
                url: "https://github.com/qzrzz/Qjiao"
            ),
            makeLinkRow(
                imageName: "AuthorLogo",
                isOriginalColor: true,
                title: L10n.t("Qzrzz"),
                subtitle: "qzrzz.com",
                url: "https://qzrzz.com/"
            ),
        ])
        addCard(projectCard)

        // 3. Acknowledgements
        let ackCard = SettingsSectionCardView(title: L10n.t("Acknowledgements"))
        ackCard.setRows([
            makeLinkRow(
                systemImage: "arrow.triangle.branch",
                title: L10n.t("Forked from egoist/kero"),
                subtitle: "egoist / kero",
                url: "https://github.com/egoist/kero"
            ),
            makeLinkRow(
                systemImage: "heart",
                title: L10n.t("Thanks to egoist"),
                subtitle: "github.com/egoist",
                url: "https://github.com/egoist"
            ),
        ])
        addCard(ackCard)
    }

    private func makeLinkRow(
        systemImage: String? = nil,
        imageName: String? = nil,
        isOriginalColor: Bool = false,
        title: String,
        subtitle: String,
        url: String
    ) -> SettingsRowView {
        let iconBox = NSView()
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 7
        iconBox.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconBox.widthAnchor.constraint(equalToConstant: 28),
            iconBox.heightAnchor.constraint(equalToConstant: 28),
        ])

        let imgView = NSImageView()
        imgView.translatesAutoresizingMaskIntoConstraints = false
        imgView.imageScaling = .scaleProportionallyDown
        if let imageName, let img = NSImage(named: imageName) {
            if !isOriginalColor {
                let copy = img.copy() as? NSImage ?? img
                copy.isTemplate = true
                imgView.image = copy
                imgView.contentTintColor = .labelColor
            } else {
                imgView.image = img
            }
        } else if let systemImage {
            imgView.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)
            imgView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            imgView.contentTintColor = .controlAccentColor
        }
        iconBox.addSubview(imgView)
        let pad: CGFloat = (imageName != nil) ? (isOriginalColor ? 4 : 6) : 5
        NSLayoutConstraint.activate([
            imgView.topAnchor.constraint(equalTo: iconBox.topAnchor, constant: pad),
            imgView.bottomAnchor.constraint(equalTo: iconBox.bottomAnchor, constant: -pad),
            imgView.leadingAnchor.constraint(equalTo: iconBox.leadingAnchor, constant: pad),
            imgView.trailingAnchor.constraint(equalTo: iconBox.trailingAnchor, constant: -pad),
        ])

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = .labelColor
        let subLabel = NSTextField(labelWithString: subtitle)
        subLabel.font = .systemFont(ofSize: 12)
        subLabel.textColor = .secondaryLabelColor
        let textStack = NSStackView(views: [titleLabel, subLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let arrow = NSImageView(image: NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)!)
        arrow.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        arrow.contentTintColor = .tertiaryLabelColor

        let content = SettingsLinkRowContentView(url: url, arrangedViews: [iconBox, textStack, spacer, arrow])
        return SettingsRowView(customContent: content)
    }

    private func addCard(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}

@MainActor
private final class SettingsLinkRowContentView: NSView {
    private let urlString: String
    private var trackingArea: NSTrackingArea?

    init(url: String, arrangedViews: [NSView]) {
        self.urlString = url
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView(views: arrangedViews)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if bounds.contains(convert(event.locationInWindow, from: nil)),
           let target = URL(string: urlString) {
            NSWorkspace.shared.open(target)
        }
    }
}
