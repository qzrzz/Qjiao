//
//  NativeCustomThemeSheet.swift
//  kero
//
//  原生 AppKit 自定义主题列表区与主题编辑器（替代 SwiftUI CustomThemeViews）。
//

import AppKit
import Combine
import Foundation

/// 向指定 NSMenu 填充 Ghostty（及可选自定义）主题条目，供设置页与自定义主题编辑器复用。
@MainActor
func populateGhosttyThemeMenu(
    _ menu: NSMenu,
    dark: Bool,
    selection: String?,
    includeCustom: Bool,
    onSelect: @escaping (String) -> Void
) {
    func themeImage(_ name: String) -> NSImage {
        let def = Theme.definition(named: name) ?? Theme.globalDefinition(dark: dark)
        return ThemePreviewImageRenderer.image(for: [def])
    }

    func makeThemeItem(_ name: String) -> NSMenuItem {
        SettingsMenuBuilder.item(
            title: name,
            image: themeImage(name),
            checked: selection == name
        ) {
            onSelect(name)
        }
    }

    if includeCustom {
        let customNames = ThemeMenuCatalog.custom(dark: dark)
        if !customNames.isEmpty {
            SettingsMenuBuilder.addSection(title: L10n.t("Custom"), to: menu)
            for name in customNames {
                menu.addItem(makeThemeItem(name))
            }
        }
    }

    for name in ThemeMenuCatalog.primary(dark: dark) {
        menu.addItem(makeThemeItem(name))
    }

    SettingsMenuBuilder.addSection(title: L10n.t("Cool"), to: menu)
    for name in ThemeMenuCatalog.cool(dark: dark) {
        menu.addItem(makeThemeItem(name))
    }

    SettingsMenuBuilder.addSection(title: L10n.t("Warm"), to: menu)
    for name in ThemeMenuCatalog.warm(dark: dark) {
        menu.addItem(makeThemeItem(name))
    }

    menu.addItem(.separator())

    let allSubmenu = NSMenu()
    let allNames = includeCustom
        ? ThemeMenuCatalog.allIncludingCustom(dark: dark)
        : ThemeMenuCatalog.all(dark: dark)
    for name in allNames {
        allSubmenu.addItem(makeThemeItem(name))
    }
    let allTitle = dark ? L10n.t("All Dark Themes") : L10n.t("All Light Themes")
    menu.addItem(SettingsMenuBuilder.submenuItem(title: allTitle, menu: allSubmenu))
}

// MARK: - Custom Themes Settings Section

/// 支持双击编辑与右键删除的自定义主题列表行。
@MainActor
private final class CustomThemeRowContentView: NSView {
    private let theme: CustomTheme
    private let onEdit: () -> Void
    private let onDelete: () -> Void

    init(theme: CustomTheme, onEdit: @escaping () -> Void, onDelete: @escaping () -> Void) {
        self.theme = theme
        self.onEdit = onEdit
        self.onDelete = onDelete
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        let swatch = NSImageView(image: ThemePreviewImageRenderer.image(for: [theme.windowDefinition]))
        swatch.translatesAutoresizingMaskIntoConstraints = false
        swatch.setContentHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(swatch)

        let infoStack = NSStackView()
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 2
        infoStack.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = NSTextField(labelWithString: theme.name)
        nameLabel.font = .systemFont(ofSize: 13)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        infoStack.addArrangedSubview(nameLabel)

        let kindLabel = NSTextField(labelWithString: theme.isDark ? L10n.t("Dark") : L10n.t("Light"))
        kindLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        kindLabel.textColor = .secondaryLabelColor
        infoStack.addArrangedSubview(kindLabel)
        row.addArrangedSubview(infoStack)

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(spacer)

        let ghosttyLabel = NSTextField(labelWithString: theme.ghosttyTheme)
        ghosttyLabel.font = .systemFont(ofSize: 11)
        ghosttyLabel.textColor = .tertiaryLabelColor
        ghosttyLabel.lineBreakMode = .byTruncatingTail
        ghosttyLabel.maximumNumberOfLines = 1
        ghosttyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(ghosttyLabel)

        let editButton = NSButton(title: L10n.t("Edit"), target: self, action: #selector(triggerEdit))
        editButton.bezelStyle = .rounded
        editButton.controlSize = .small
        editButton.toolTip = L10n.t("Edit")
        editButton.setContentHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(editButton)

        let trashButton = NSButton()
        trashButton.bezelStyle = .regularSquare
        trashButton.isBordered = false
        trashButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: L10n.t("Delete"))
        trashButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        trashButton.contentTintColor = .secondaryLabelColor
        trashButton.toolTip = L10n.t("Delete")
        trashButton.target = self
        trashButton.action = #selector(triggerDelete)
        trashButton.translatesAutoresizingMaskIntoConstraints = false
        trashButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        trashButton.heightAnchor.constraint(equalToConstant: 22).isActive = true
        row.addArrangedSubview(trashButton)

        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(triggerEdit))
        doubleClick.numberOfClicksRequired = 2
        addGestureRecognizer(doubleClick)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(SettingsMenuBuilder.item(title: L10n.t("Edit")) { [weak self] in
            self?.onEdit()
        })
        let deleteItem = SettingsMenuBuilder.item(
            title: L10n.t("Delete"),
            image: NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        ) { [weak self] in
            self?.onDelete()
        }
        menu.addItem(deleteItem)
        return menu
    }

    @objc private func triggerEdit() { onEdit() }
    @objc private func triggerDelete() { onDelete() }
}

/// Settings → General 中的自定义主题管理分区。
@MainActor
final class NativeCustomThemesSectionView: NSView {
    let card: SettingsSectionCardView
    private(set) var activeSheet: NativeCustomThemeEditorSheet?

    override init(frame frameRect: NSRect) {
        self.card = SettingsSectionCardView(title: L10n.t("Custom Themes"))
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reload() {
        card.setTitle(L10n.t("Custom Themes"))
        var rows: [SettingsRowView] = []
        let themes = CustomThemeStore.shared.themes
        if themes.isEmpty {
            let emptyLabel = NSTextField(wrappingLabelWithString: L10n.t(
                "No custom themes yet. Create one to set window colors and pair a Ghostty terminal theme."
            ))
            emptyLabel.font = .systemFont(ofSize: 12)
            emptyLabel.textColor = .secondaryLabelColor
            rows.append(SettingsRowView(customContent: emptyLabel))
        } else {
            for theme in themes {
                let rowContent = CustomThemeRowContentView(
                    theme: theme,
                    onEdit: { [weak self] in
                        self?.openEditor(draft: theme, isNew: false)
                    },
                    onDelete: {
                        try? CustomThemeStore.shared.delete(id: theme.id)
                    }
                )
                rows.append(SettingsRowView(customContent: rowContent))
            }
        }

        let footerContainer = NSView()
        footerContainer.translatesAutoresizingMaskIntoConstraints = false
        let newButton = SettingsMenuTriggerButton()
        newButton.update(
            title: L10n.t("New Custom Theme"),
            image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        )
        newButton.menuProvider = { [weak self] in
            let menu = NSMenu()
            menu.addItem(SettingsMenuBuilder.item(title: L10n.t("New Dark Theme…")) {
                self?.openEditor(draft: CustomTheme.makeDraft(isDark: true), isNew: true)
            })
            menu.addItem(SettingsMenuBuilder.item(title: L10n.t("New Light Theme…")) {
                self?.openEditor(draft: CustomTheme.makeDraft(isDark: false), isNew: true)
            })
            return menu
        }
        footerContainer.addSubview(newButton)
        NSLayoutConstraint.activate([
            newButton.topAnchor.constraint(equalTo: footerContainer.topAnchor),
            newButton.bottomAnchor.constraint(equalTo: footerContainer.bottomAnchor),
            newButton.trailingAnchor.constraint(equalTo: footerContainer.trailingAnchor),
            newButton.leadingAnchor.constraint(greaterThanOrEqualTo: footerContainer.leadingAnchor),
        ])
        rows.append(SettingsRowView(customContent: footerContainer))
        card.setRows(rows)
    }

    @discardableResult
    func openEditor(draft: CustomTheme, isNew: Bool) -> NativeCustomThemeEditorSheet {
        if let existing = activeSheet {
            closeEditor(existing)
        }
        let sheet = NativeCustomThemeEditorSheet(draft: draft, isNew: isNew) { [weak self] closed in
            if self?.activeSheet === closed {
                self?.activeSheet = nil
            }
        }
        activeSheet = sheet
        if let parent = window {
            parent.beginSheet(sheet) { _ in }
        }
        return sheet
    }

    private func closeEditor(_ sheet: NativeCustomThemeEditorSheet) {
        if let parent = sheet.sheetParent {
            parent.endSheet(sheet)
        } else {
            sheet.close()
        }
    }
}

// MARK: - Custom Theme Editor Sheet

/// 原生 AppKit 自定义主题编辑器弹窗：支持实时预览，取消/关闭时完整恢复打开前状态。
@MainActor
final class NativeCustomThemeEditorSheet: NSWindow, NSTextFieldDelegate, NSWindowDelegate {
    private(set) var draft: CustomTheme
    let isNew: Bool
    private let onDismiss: (NativeCustomThemeEditorSheet) -> Void

    private var hasSaved = false
    private let initialThemes: [CustomTheme]
    private let initialThemeDark: String
    private let initialThemeLight: String
    private let initialAppTheme: AppTheme

    private let nameField = NSTextField()
    private let infoCard = SettingsSectionCardView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let errorRow: SettingsRowView
    private let appearanceSegment = NSSegmentedControl()

    private let bgWell = NSColorWell()
    private let fgWell = NSColorWell()
    private let accentWell = NSColorWell()
    private let bgHexLabel = NSTextField(labelWithString: "")
    private let fgHexLabel = NSTextField(labelWithString: "")
    private let accentHexLabel = NSTextField(labelWithString: "")
    private let previewImageView = NSImageView()

    private let ghosttyButton = SettingsMenuTriggerButton()
    private let followBgCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let saveButton = NSButton()

    init(
        draft: CustomTheme,
        isNew: Bool,
        onDismiss: @escaping (NativeCustomThemeEditorSheet) -> Void
    ) {
        self.draft = draft
        self.isNew = isNew
        self.onDismiss = onDismiss
        self.initialThemes = CustomThemeStore.shared.themes
        self.initialThemeDark = AppSettings.shared.themeDark
        self.initialThemeLight = AppSettings.shared.themeLight
        self.initialAppTheme = AppSettings.shared.theme

        self.errorLabel.font = .systemFont(ofSize: 11)
        self.errorLabel.textColor = .systemRed
        self.errorRow = SettingsRowView(customContent: errorLabel)
        self.errorRow.isHidden = true

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 520),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
        delegate = self
        title = isNew ? L10n.t("New Custom Theme") : L10n.t("Edit Custom Theme")

        buildUI()
        syncControlsFromDraft()
        updateLivePreview()
    }

    private func buildUI() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 520))
        contentView = root

        let headerView = NSView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        let headerLabel = NSTextField(labelWithString: isNew ? L10n.t("New Custom Theme") : L10n.t("Edit Custom Theme"))
        headerLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(headerLabel)
        NSLayoutConstraint.activate([
            headerLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 16),
            headerLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerView.trailingAnchor, constant: -16),
            headerLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 14),
            headerLabel.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -12),
        ])

        let topDivider = NSBox()
        topDivider.boxType = .separator
        topDivider.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true

        let doc = SettingsFlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc

        let formStack = NSStackView()
        formStack.orientation = .vertical
        formStack.alignment = .leading
        formStack.spacing = 14
        formStack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(formStack)

        NSLayoutConstraint.activate([
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            formStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 14),
            formStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -14),
            formStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 16),
            formStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -16),
        ])

        // 1. 基本信息区
        nameField.placeholderString = L10n.t("Name")
        nameField.bezelStyle = .roundedBezel
        nameField.delegate = self
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.widthAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true

        appearanceSegment.segmentCount = 2
        appearanceSegment.setLabel(L10n.t("Dark"), forSegment: 0)
        appearanceSegment.setLabel(L10n.t("Light"), forSegment: 1)
        appearanceSegment.segmentStyle = .rounded
        appearanceSegment.target = self
        appearanceSegment.action = #selector(appearanceChanged)

        infoCard.setRows([
            SettingsRowView(title: L10n.t("Name"), trailing: nameField),
            errorRow,
            SettingsRowView(title: L10n.t("Appearance"), trailing: appearanceSegment),
        ])
        formStack.addArrangedSubview(infoCard)
        infoCard.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true

        // 2. 窗口配色区
        let colorsCard = SettingsSectionCardView(title: L10n.t("Window Colors"))
        let textHint = NSTextField(wrappingLabelWithString: L10n.t("Used for sidebar, tabs, and panel labels."))
        textHint.font = .systemFont(ofSize: 11)
        textHint.textColor = .secondaryLabelColor

        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            previewImageView.widthAnchor.constraint(equalToConstant: 42),
            previewImageView.heightAnchor.constraint(equalToConstant: 28),
        ])

        colorsCard.setRows([
            makeColorRow(title: L10n.t("Background"), well: bgWell, hexLabel: bgHexLabel, action: #selector(colorChanged(_:))),
            makeColorRow(title: L10n.t("Text"), well: fgWell, hexLabel: fgHexLabel, action: #selector(colorChanged(_:))),
            SettingsRowView(customContent: textHint),
            makeColorRow(title: L10n.t("Accent"), well: accentWell, hexLabel: accentHexLabel, action: #selector(colorChanged(_:))),
            SettingsRowView(title: L10n.t("Preview"), trailing: previewImageView),
        ])
        formStack.addArrangedSubview(colorsCard)
        colorsCard.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true

        // 3. 终端主题区
        let termCard = SettingsSectionCardView(title: L10n.t("Terminal Theme"))
        let termDesc = NSTextField(wrappingLabelWithString: L10n.t("Ghostty theme used for the terminal palette."))
        termDesc.font = .systemFont(ofSize: 12)
        termDesc.textColor = .secondaryLabelColor

        ghosttyButton.menuProvider = { [weak self] in
            self?.buildGhosttyMenu() ?? NSMenu()
        }

        let followRowContent = NSStackView()
        followRowContent.orientation = .horizontal
        followRowContent.alignment = .top
        followRowContent.spacing = 8
        followRowContent.translatesAutoresizingMaskIntoConstraints = false

        followBgCheck.target = self
        followBgCheck.action = #selector(followBackgroundToggled)
        followBgCheck.setContentHuggingPriority(.required, for: .horizontal)
        followRowContent.addArrangedSubview(followBgCheck)

        let followLabels = NSStackView()
        followLabels.orientation = .vertical
        followLabels.alignment = .leading
        followLabels.spacing = 2
        let followTitle = NSTextField(labelWithString: L10n.t("Follow background color"))
        followTitle.font = .systemFont(ofSize: 13)
        let followSub = NSTextField(wrappingLabelWithString: L10n.t("Use the custom theme background for the terminal background."))
        followSub.font = .systemFont(ofSize: 11)
        followSub.textColor = .secondaryLabelColor
        followLabels.addArrangedSubview(followTitle)
        followLabels.addArrangedSubview(followSub)
        followRowContent.addArrangedSubview(followLabels)

        termCard.setRows([
            SettingsRowView(title: L10n.t("Ghostty"), description: termDesc.stringValue, trailing: ghosttyButton),
            SettingsRowView(customContent: followRowContent),
        ])
        formStack.addArrangedSubview(termCard)
        termCard.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true

        let bottomDivider = NSBox()
        bottomDivider.boxType = .separator
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false

        let footerView = NSView()
        footerView.translatesAutoresizingMaskIntoConstraints = false

        let footerStack = NSStackView()
        footerStack.orientation = .horizontal
        footerStack.alignment = .centerY
        footerStack.spacing = 8
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(footerStack)

        if !isNew {
            let deleteBtn = NSButton(title: L10n.t("Delete"), target: self, action: #selector(deleteTapped))
            deleteBtn.bezelStyle = .rounded
            deleteBtn.hasDestructiveAction = true
            footerStack.addArrangedSubview(deleteBtn)
        }

        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        footerStack.addArrangedSubview(footerSpacer)

        let cancelBtn = NSButton(title: L10n.t("Cancel"), target: self, action: #selector(cancelTapped))
        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"
        footerStack.addArrangedSubview(cancelBtn)

        saveButton.title = L10n.t("Save")
        saveButton.target = self
        saveButton.action = #selector(saveTapped)
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        footerStack.addArrangedSubview(saveButton)

        NSLayoutConstraint.activate([
            footerStack.topAnchor.constraint(equalTo: footerView.topAnchor, constant: 12),
            footerStack.bottomAnchor.constraint(equalTo: footerView.bottomAnchor, constant: -12),
            footerStack.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 16),
            footerStack.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -16),
        ])

        root.addSubview(headerView)
        root.addSubview(topDivider)
        root.addSubview(scroll)
        root.addSubview(bottomDivider)
        root.addSubview(footerView)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: root.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            topDivider.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            topDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 1),

            scroll.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            bottomDivider.topAnchor.constraint(equalTo: scroll.bottomAnchor),
            bottomDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomDivider.heightAnchor.constraint(equalToConstant: 1),

            footerView.topAnchor.constraint(equalTo: bottomDivider.bottomAnchor),
            footerView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            footerView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
    }

    private func makeColorRow(
        title: String,
        well: NSColorWell,
        hexLabel: NSTextField,
        action: Selector
    ) -> SettingsRowView {
        well.supportsAlpha = false
        well.target = self
        well.action = action
        well.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            well.widthAnchor.constraint(equalToConstant: 42),
            well.heightAnchor.constraint(equalToConstant: 24),
        ])

        hexLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        hexLabel.textColor = .secondaryLabelColor
        hexLabel.alignment = .right
        hexLabel.translatesAutoresizingMaskIntoConstraints = false
        hexLabel.widthAnchor.constraint(equalToConstant: 66).isActive = true

        let trailing = NSStackView(views: [well, hexLabel])
        trailing.orientation = .horizontal
        trailing.alignment = .centerY
        trailing.spacing = 8
        return SettingsRowView(title: title, trailing: trailing)
    }

    private func syncControlsFromDraft() {
        nameField.stringValue = draft.name
        appearanceSegment.selectedSegment = draft.isDark ? 0 : 1
        bgWell.color = draft.backgroundNSColor
        fgWell.color = draft.foregroundNSColor
        accentWell.color = draft.accentNSColor
        updateHexAndPreviewLabels()
        followBgCheck.state = draft.followBackground ? .on : .off
        updateSaveButtonEnabled()
    }

    private func updateHexAndPreviewLabels() {
        bgHexLabel.stringValue = "#\(draft.background)"
        fgHexLabel.stringValue = "#\(draft.foreground)"
        accentHexLabel.stringValue = "#\(draft.accent)"
        previewImageView.image = ThemePreviewImageRenderer.image(for: [draft.windowDefinition])
        let def = Theme.builtinOrGhosttyDefinition(named: draft.ghosttyTheme)
            ?? Theme.globalDefinition(dark: draft.isDark)
        ghosttyButton.update(
            title: draft.ghosttyTheme,
            image: ThemePreviewImageRenderer.image(for: [def])
        )
    }

    private func buildGhosttyMenu() -> NSMenu {
        let menu = NSMenu()
        populateGhosttyThemeMenu(
            menu,
            dark: draft.isDark,
            selection: draft.ghosttyTheme,
            includeCustom: false
        ) { [weak self] picked in
            guard let self else { return }
            self.draft.ghosttyTheme = picked
            self.updateHexAndPreviewLabels()
            self.updateLivePreview()
        }
        return menu
    }

    private func updateSaveButtonEnabled() {
        saveButton.isEnabled = !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func setNameForTesting(_ name: String) {
        draft.name = name
        nameField.stringValue = name
        updateSaveButtonEnabled()
        updateLivePreview()
    }

    func setAccentColorForTesting(_ color: NSColor) {
        draft.accent = CustomTheme.hex(from: color)
        accentWell.color = color
        updateHexAndPreviewLabels()
        updateLivePreview()
    }

    func performSaveForTesting() { saveTapped() }
    func performCancelForTesting() { cancelTapped() }

    // MARK: - Actions & Delegate

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === nameField else { return }
        draft.name = field.stringValue
        updateSaveButtonEnabled()
        updateLivePreview()
    }

    @objc private func appearanceChanged() {
        let isDark = appearanceSegment.selectedSegment == 0
        draft.isDark = isDark
        let ghosttyIsDark = Theme.builtinOrGhosttyIsDark(named: draft.ghosttyTheme)
        if (ghosttyIsDark ?? isDark) != isDark {
            draft.ghosttyTheme = isDark ? Theme.defaultDarkThemeName : Theme.defaultLightThemeName
        }
        updateHexAndPreviewLabels()
        updateLivePreview()
    }

    @objc private func colorChanged(_ sender: NSColorWell) {
        if sender === bgWell {
            draft.background = CustomTheme.hex(from: sender.color)
        } else if sender === fgWell {
            draft.foreground = CustomTheme.hex(from: sender.color)
        } else if sender === accentWell {
            draft.accent = CustomTheme.hex(from: sender.color)
        }
        updateHexAndPreviewLabels()
        updateLivePreview()
    }

    @objc private func followBackgroundToggled() {
        draft.followBackground = (followBgCheck.state == .on)
        updateLivePreview()
    }

    @objc private func deleteTapped() {
        hasSaved = true
        try? CustomThemeStore.shared.delete(id: draft.id)
        closeSheetWindow()
    }

    @objc private func cancelTapped() {
        restoreOriginalState()
        closeSheetWindow()
    }

    @objc private func saveTapped() {
        var theme = draft
        theme.name = theme.name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try CustomThemeStore.shared.save(theme)
            hasSaved = true
            if theme.isDark {
                AppSettings.shared.themeDark = theme.name
            } else {
                AppSettings.shared.themeLight = theme.name
            }
            errorRow.isHidden = true
            infoCard.refreshVisibleDividers()
            closeSheetWindow()
        } catch {
            hasSaved = false
            errorLabel.stringValue = error.localizedDescription
            errorRow.isHidden = false
            infoCard.refreshVisibleDividers()
        }
    }

    private func closeSheetWindow() {
        if let parent = sheetParent {
            parent.endSheet(self)
        } else {
            close()
        }
        onDismiss(self)
    }

    func windowWillClose(_ notification: Notification) {
        restoreOriginalState()
        onDismiss(self)
    }

    // MARK: - Live preview & rollback

    private func updateLivePreview() {
        var current = draft
        let trimmed = current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = trimmed.isEmpty ? "Preview Theme" : trimmed
        current.name = effectiveName

        var previewThemes = initialThemes
        if let idx = previewThemes.firstIndex(where: { $0.id == current.id }) {
            previewThemes[idx] = current
        } else {
            previewThemes.removeAll { $0.name == effectiveName }
            previewThemes.append(current)
        }

        Theme.reloadCustomThemes(previewThemes)
        if current.isDark {
            AppSettings.shared.themeDark = effectiveName
        } else {
            AppSettings.shared.themeLight = effectiveName
        }
        Theme.reloadSelection(
            light: AppSettings.shared.themeLight,
            dark: AppSettings.shared.themeDark
        )
        Theme.changes.objectWillChange.send()
        TerminalManager.refreshAllAppearances()
    }

    func restoreOriginalState() {
        guard !hasSaved else { return }
        Theme.reloadCustomThemes(initialThemes)
        AppSettings.shared.themeDark = initialThemeDark
        AppSettings.shared.themeLight = initialThemeLight
        AppSettings.shared.theme = initialAppTheme
        Theme.setAppThemePreference(initialAppTheme)
        Theme.reloadSelection(
            light: initialThemeLight.isEmpty ? Theme.defaultLightThemeName : initialThemeLight,
            dark: initialThemeDark.isEmpty ? Theme.defaultDarkThemeName : initialThemeDark
        )
        Theme.changes.objectWillChange.send()
        TerminalManager.refreshAllAppearances()
    }
}
