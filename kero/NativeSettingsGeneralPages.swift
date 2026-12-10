//
//  NativeSettingsGeneralPages.swift
//  kero
//
//  设置窗口 General / AI / Terminal 三个原生 AppKit 分页。
//

import AppKit
import Foundation

// MARK: - Appearance Miniature Window Preview

/// 系统设置风格的主题外观卡片选择器（System / Light / Dark 缩略图）。
@MainActor
final class NativeThemePickerView: NSView {
    private var optionViews: [(AppTheme, ThemeOptionButton)] = []
    private var selection: AppTheme
    private let onSelect: (AppTheme) -> Void

    init(selection: AppTheme, onSelect: @escaping (AppTheme) -> Void) {
        self.selection = selection
        self.onSelect = onSelect
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        for theme in AppTheme.allCases {
            let option = ThemeOptionButton(theme: theme, isSelected: theme == selection) { [weak self] in
                self?.onSelect(theme)
            }
            optionViews.append((theme, option))
            stack.addArrangedSubview(option)
        }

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

    func update(selection: AppTheme) {
        self.selection = selection
        for (theme, view) in optionViews {
            view.setSelected(theme == selection)
            view.redrawPreview()
        }
    }
}

@MainActor
private final class ThemeOptionButton: NSView {
    private let theme: AppTheme
    private let previewView: MiniWindowPreviewCanvas
    private let titleLabel = NSTextField(labelWithString: "")
    private var isSelected: Bool
    private let onSelect: () -> Void

    init(theme: AppTheme, isSelected: Bool, onSelect: @escaping () -> Void) {
        self.theme = theme
        self.isSelected = isSelected
        self.onSelect = onSelect
        self.previewView = MiniWindowPreviewCanvas(theme: theme)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        stack.addArrangedSubview(previewView)
        titleLabel.stringValue = theme.title
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        stack.addArrangedSubview(titleLabel)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(theme.title)
        applySelectionStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSelected(_ selected: Bool) {
        isSelected = selected
        setAccessibilityValue(selected ? 1 : 0)
        applySelectionStyle()
    }

    func redrawPreview() {
        titleLabel.stringValue = theme.title
        previewView.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySelectionStyle()
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onSelect()
        }
    }

    private func applySelectionStyle() {
        layer?.backgroundColor = isSelected
            ? NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
            : NSColor.clear.cgColor
        layer?.borderWidth = isSelected ? 2 : 0
        layer?.borderColor = isSelected ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
        titleLabel.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .regular)
        titleLabel.textColor = isSelected ? .labelColor : .secondaryLabelColor
    }
}

/// 用实际主题色绘制微型窗口缩略图（System 为左亮右暗对半拼接）。
@MainActor
private final class MiniWindowPreviewCanvas: NSView {
    private let theme: AppTheme
    private static let previewSize = NSSize(width: 76, height: 50)

    init(theme: AppTheme) {
        self.theme = theme
        super.init(frame: NSRect(origin: .zero, size: Self.previewSize))
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.previewSize.width),
            heightAnchor.constraint(equalToConstant: Self.previewSize.height),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let bounds = self.bounds
        let clipPath = NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7)
        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()

        switch theme {
        case .light:
            drawMiniWindow(dark: false, rect: bounds)
        case .dark:
            drawMiniWindow(dark: true, rect: bounds)
        case .system:
            drawMiniWindow(dark: false, rect: bounds)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: NSRect(
                x: bounds.midX, y: bounds.minY,
                width: bounds.width / 2, height: bounds.height
            )).addClip()
            drawMiniWindow(dark: true, rect: bounds)
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.restoreGraphicsState()

        NSColor.labelColor.withAlphaComponent(0.15).setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 7, yRadius: 7)
        border.lineWidth = 0.5
        border.stroke()
    }

    private func drawMiniWindow(dark: Bool, rect: NSRect) {
        let colors = Theme.globalTerminal(dark: dark)
        let fg = colors.foreground
        let sidebarWidth: CGFloat = 22

        Theme.globalSidebarFill(dark: dark).setFill()
        NSBezierPath(rect: NSRect(x: rect.minX, y: rect.minY, width: sidebarWidth, height: rect.height)).fill()

        colors.background.setFill()
        NSBezierPath(rect: NSRect(
            x: rect.minX + sidebarWidth, y: rect.minY,
            width: rect.width - sidebarWidth, height: rect.height
        )).fill()

        // 红黄绿交通灯
        let dots = [0xFF5F57, 0xFEBC2E, 0x28C840]
        for (idx, hex) in dots.enumerated() {
            let color = NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: 1
            )
            color.setFill()
            let dotRect = NSRect(x: 5 + CGFloat(idx) * 6, y: 5, width: 3.5, height: 3.5)
            NSBezierPath(ovalIn: dotRect).fill()
        }

        // 侧栏线条
        fg.withAlphaComponent(0.35).setFill()
        drawBar(x: 5, y: 14.5, width: 11)
        drawBar(x: 5, y: 20, width: 8)
        drawBar(x: 5, y: 25.5, width: 11)

        // 右侧标签与终端文本行
        let mainX = sidebarWidth + 5
        fg.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: NSRect(x: mainX, y: 5, width: 14, height: 5), xRadius: 1.5, yRadius: 1.5).fill()

        colors.cursor.setFill()
        drawBar(x: mainX, y: 14.5, width: 3)
        fg.withAlphaComponent(0.8).setFill()
        drawBar(x: mainX + 5, y: 14.5, width: 22)

        fg.withAlphaComponent(0.45).setFill()
        drawBar(x: mainX, y: 20.5, width: 30)
        drawBar(x: mainX, y: 26.5, width: 16)

        colors.cursor.setFill()
        drawBar(x: mainX, y: 32.5, width: 3)
        fg.withAlphaComponent(0.8).setFill()
        drawBar(x: mainX + 5, y: 32.5, width: 7)
    }

    private func drawBar(x: CGFloat, y: CGFloat, width: CGFloat) {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: 2.5), xRadius: 1, yRadius: 1).fill()
    }
}

// MARK: - General Page

@MainActor
final class NativeGeneralSettingsPage: NSView {
    private let stack = NSStackView()
    private let settings = AppSettings.shared
    private let updater = Updater.shared

    private var languagePopup: SettingsPopUpControl<AppLanguage>!
    private var themePicker: NativeThemePickerView!
    private var darkColorButton = SettingsMenuTriggerButton()
    private var lightColorButton = SettingsMenuTriggerButton()
    private var overrideHintRow: SettingsRowView!
    private let overrideHintLabel = NSTextField(wrappingLabelWithString: "")
    private let overrideHintIcon = NSImageView()
    private var tabsLayoutPopup: SettingsPopUpControl<TabsLayoutMode>!
    private var shortPathToggle: SettingsToggleControl!
    private var sidebarFontSlider: SettingsSliderRowControl!

    private var customThemesSection = NativeCustomThemesSectionView()

    private var windowOpacitySlider: SettingsSliderRowControl!
    private var terminalOpacitySlider: SettingsSliderRowControl!

    private var visualEffectsCard: SettingsSectionCardView!
    private var materialPopup: SettingsPopUpControl<String>!
    private var blendingPopup: SettingsPopUpControl<String>!
    private var statePopup: SettingsPopUpControl<String>!
    private var visualAlphaSlider: SettingsSliderRowControl!

    private var masterSoundToggle: SettingsToggleControl!
    private var soundControls: [(
        kind: SoundEffects.Kind,
        button: SettingsMenuTriggerButton,
        previewBtn: NSButton,
        toggle: SettingsToggleControl,
        keyPath: ReferenceWritableKeyPath<AppSettings, Bool>,
        nameKeyPath: ReferenceWritableKeyPath<AppSettings, String>
    )] = []

    private var resetButton: NSButton!
    private var autoUpdateToggle: SettingsToggleControl!
    private var checkUpdatesButton: NSButton!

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
        soundControls.removeAll()

        // 1. Language
        let langCard = SettingsSectionCardView(title: L10n.t("Language"))
        languagePopup = SettingsPopUpControl<AppLanguage>(
            entries: AppLanguage.allCases.map { .item(title: $0.nativeDisplayName, value: $0) },
            selected: settings.language
        ) { [weak self] lang in
            self?.settings.language = lang
        }
        langCard.setRows([
            SettingsRowView(
                title: L10n.t("Interface language"),
                description: L10n.t("Choose the language used for menus, settings, and panels."),
                trailing: languagePopup.button
            )
        ])
        addCard(langCard)

        // 2. Appearance
        let appearanceCard = SettingsSectionCardView(title: L10n.t("Appearance"))
        themePicker = NativeThemePickerView(selection: settings.theme) { [weak self] picked in
            self?.settings.theme = picked
        }

        darkColorButton.menuProvider = { [weak self] in
            let menu = NSMenu()
            populateGhosttyThemeMenu(menu, dark: true, selection: self?.settings.themeDark, includeCustom: true) { name in
                self?.settings.themeDark = name
            }
            return menu
        }
        lightColorButton.menuProvider = { [weak self] in
            let menu = NSMenu()
            populateGhosttyThemeMenu(menu, dark: false, selection: self?.settings.themeLight, includeCustom: true) { name in
                self?.settings.themeLight = name
            }
            return menu
        }

        overrideHintIcon.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        overrideHintIcon.contentTintColor = Theme.cursor
        overrideHintIcon.setContentHuggingPriority(.required, for: .horizontal)
        overrideHintLabel.font = .systemFont(ofSize: 12)
        overrideHintLabel.textColor = Theme.secondaryForeground
        let hintStack = NSStackView(views: [overrideHintIcon, overrideHintLabel])
        hintStack.orientation = .horizontal
        hintStack.alignment = .top
        hintStack.spacing = 6
        overrideHintRow = SettingsRowView(customContent: hintStack)

        tabsLayoutPopup = SettingsPopUpControl<TabsLayoutMode>(
            entries: TabsLayoutMode.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.tabsLayoutMode
        ) { [weak self] mode in
            self?.settings.tabsLayoutMode = mode
        }

        shortPathToggle = SettingsToggleControl(isOn: settings.displayShortDirPath) { [weak self] on in
            self?.settings.displayShortDirPath = on
        }

        sidebarFontSlider = SettingsSliderRowControl(
            title: L10n.t("Sidebar font size"),
            description: L10n.t("Scales text in both sidebars while preserving the existing visual hierarchy."),
            value: settings.sidebarFontSize,
            range: AppSettings.sidebarFontSizeRange,
            step: 1,
            valueWidth: 44,
            includeStepper: true,
            formatter: { "\(Int($0.rounded())) pt" },
            onChange: { [weak self] val in
                self?.settings.sidebarFontSize = val
            }
        )

        appearanceCard.setRows([
            SettingsRowView(title: L10n.t("Theme"), trailing: themePicker),
            SettingsRowView(title: L10n.t("Dark colors"), trailing: darkColorButton),
            SettingsRowView(title: L10n.t("Light colors"), trailing: lightColorButton),
            overrideHintRow,
            SettingsRowView(
                title: L10n.t("Tabs Layout"),
                description: L10n.t("Scroll overflows with a scrollbar; Elastic shrinks inactive tabs (left first) into icons before scrolling; Wrap keeps tab width and flows onto up to 3 rows."),
                trailing: tabsLayoutPopup.button,
                alignment: .top
            ),
            SettingsRowView(
                title: L10n.t("Short Directory Path"),
                description: L10n.t("Display ~ instead of home directory path."),
                trailing: shortPathToggle.switchControl
            ),
            SettingsRowView(customContent: sidebarFontSlider),
        ])
        addCard(appearanceCard)

        // 3. Custom Themes
        customThemesSection.reload()
        addCard(customThemesSection)

        // 4. Window Opacity
        let windowCard = SettingsSectionCardView(title: L10n.t("Window"))
        windowOpacitySlider = SettingsSliderRowControl(
            title: L10n.t("Window background opacity"),
            value: settings.windowBackgroundOpacity,
            range: AppSettings.backgroundOpacityRange,
            step: 0.05,
            valueWidth: 42,
            formatter: { "\(Int(($0 * 100).rounded()))%" },
            onChange: { [weak self] val in
                self?.settings.windowBackgroundOpacity = val
            }
        )
        terminalOpacitySlider = SettingsSliderRowControl(
            title: L10n.t("Terminal background opacity"),
            value: settings.terminalBackgroundOpacity,
            range: AppSettings.backgroundOpacityRange,
            step: 0.05,
            valueWidth: 42,
            formatter: { "\(Int(($0 * 100).rounded()))%" },
            onChange: { [weak self] val in
                self?.settings.terminalBackgroundOpacity = val
            }
        )
        windowCard.setRows([
            SettingsRowView(customContent: windowOpacitySlider),
            SettingsRowView(customContent: terminalOpacitySlider),
        ])
        addCard(windowCard)

        // 5. Conditional Visual Effects (仅 windowBackgroundOpacity < 1 时显示)
        visualEffectsCard = SettingsSectionCardView()
        let vfxDesc = NSTextField(wrappingLabelWithString: L10n.t("Window visual effect material when the window is transparent."))
        vfxDesc.font = .systemFont(ofSize: 12.5)
        vfxDesc.textColor = .secondaryLabelColor

        materialPopup = SettingsPopUpControl<String>(
            entries: [
                .item(title: L10n.t("Under Window (Default)"), value: "underWindowBackground"),
                .item(title: L10n.t("Sidebar"), value: "sidebar"),
                .item(title: L10n.t("HUD Panel"), value: "hud"),
                .item(title: L10n.t("Popover"), value: "popover"),
                .item(title: L10n.t("Menu"), value: "menu"),
                .item(title: L10n.t("Header View"), value: "headerView"),
                .item(title: L10n.t("Titlebar"), value: "titlebar"),
            ],
            selected: settings.visualEffectMaterial
        ) { [weak self] mat in
            self?.settings.visualEffectMaterial = mat
        }
        blendingPopup = SettingsPopUpControl<String>(
            entries: [
                .item(title: L10n.t("Behind Window"), value: "behindWindow"),
                .item(title: L10n.t("Within Window"), value: "withinWindow"),
            ],
            selected: settings.visualEffectBlendingMode
        ) { [weak self] mode in
            self?.settings.visualEffectBlendingMode = mode
        }
        statePopup = SettingsPopUpControl<String>(
            entries: [
                .item(title: L10n.t("Follow Application"), value: "followsApp"),
                .item(title: L10n.t("Follow Window Focus"), value: "followsWindow"),
                .item(title: L10n.t("Always Active"), value: "active"),
                .item(title: L10n.t("Always Inactive"), value: "inactive"),
            ],
            selected: settings.visualEffectState
        ) { [weak self] state in
            self?.settings.visualEffectState = state
        }
        visualAlphaSlider = SettingsSliderRowControl(
            title: L10n.t("Visual effect alpha"),
            value: settings.visualEffectAlpha,
            range: AppSettings.backgroundOpacityRange,
            step: 0.05,
            valueWidth: 42,
            formatter: { "\(Int(($0 * 100).rounded()))%" },
            onChange: { [weak self] val in
                self?.settings.visualEffectAlpha = val
            }
        )
        visualEffectsCard.setRows([
            SettingsRowView(customContent: vfxDesc),
            SettingsRowView(title: L10n.t("Effect material"), trailing: materialPopup.button),
            SettingsRowView(title: L10n.t("Blending mode"), trailing: blendingPopup.button),
            SettingsRowView(title: L10n.t("Active state"), trailing: statePopup.button),
            SettingsRowView(customContent: visualAlphaSlider),
        ])
        addCard(visualEffectsCard)

        // 6. Sound Effects
        let soundCard = SettingsSectionCardView(title: L10n.t("Sound Effects"))
        masterSoundToggle = SettingsToggleControl(isOn: settings.soundEffectsEnabled) { [weak self] on in
            self?.settings.soundEffectsEnabled = on
        }
        var soundRows: [SettingsRowView] = [
            SettingsRowView(
                title: L10n.t("Sound effects"),
                description: L10n.t("Play a sound when terminal commands finish or fail, and when an agent completes its work."),
                trailing: masterSoundToggle.switchControl
            ),
        ]
        let soundSpecs: [(String, SoundEffects.Kind, ReferenceWritableKeyPath<AppSettings, Bool>, ReferenceWritableKeyPath<AppSettings, String>)] = [
            (L10n.t("Command succeeded"), .commandSucceeded, \.commandSucceededSoundEnabled, \.commandSucceededSoundName),
            (L10n.t("Command failed"), .commandFailed, \.commandFailedSoundEnabled, \.commandFailedSoundName),
            (L10n.t("Agent completed"), .agentCompleted, \.agentCompletedSoundEnabled, \.agentCompletedSoundName),
            (L10n.t("Agent blocked"), .agentBlocked, \.agentBlockedSoundEnabled, \.agentBlockedSoundName),
        ]
        for spec in soundSpecs {
            soundRows.append(makeSoundRow(title: spec.0, kind: spec.1, enabledKey: spec.2, nameKey: spec.3))
        }
        soundCard.setRows(soundRows)
        addCard(soundCard)

        // 7. Defaults
        let defaultsCard = SettingsSectionCardView(title: L10n.t("Defaults"))
        let defaultsLabel = NSTextField(wrappingLabelWithString: L10n.t("Restore all Qjiao preferences to their defaults."))
        defaultsLabel.font = .systemFont(ofSize: 12.5)
        defaultsLabel.textColor = .secondaryLabelColor
        resetButton = NSButton(title: L10n.t("Reset to Defaults"), target: self, action: #selector(resetDefaultsTapped))
        resetButton.bezelStyle = .rounded
        let defaultsContent = NSStackView(views: [defaultsLabel, resetButton])
        defaultsContent.orientation = .horizontal
        defaultsContent.alignment = .centerY
        defaultsContent.spacing = 12
        defaultsLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        resetButton.setContentHuggingPriority(.required, for: .horizontal)
        defaultsCard.setRows([SettingsRowView(customContent: defaultsContent)])
        addCard(defaultsCard)

        // 8. Updates
        let updatesCard = SettingsSectionCardView(title: L10n.t("Updates"))
        autoUpdateToggle = SettingsToggleControl(isOn: updater.automaticallyChecksForUpdates) { [weak self] on in
            self?.updater.automaticallyChecksForUpdates = on
        }
        checkUpdatesButton = NSButton(title: L10n.t("Check for Updates…"), target: self, action: #selector(checkUpdatesTapped))
        checkUpdatesButton.bezelStyle = .rounded
        updatesCard.setRows([
            SettingsRowView(title: L10n.t("Automatically check for updates"), trailing: autoUpdateToggle.switchControl),
            SettingsRowView(title: "", trailing: checkUpdatesButton),
        ])
        addCard(updatesCard)

        syncState()
    }

    func syncState() {
        languagePopup.setEntries(
            AppLanguage.allCases.map { .item(title: $0.nativeDisplayName, value: $0) },
            selected: settings.language
        )
        themePicker.update(selection: settings.theme)

        let darkDef = Theme.definition(named: settings.themeDark) ?? Theme.globalDefinition(dark: true)
        darkColorButton.update(
            title: settings.themeDark,
            image: ThemePreviewImageRenderer.image(for: [darkDef])
        )
        let lightDef = Theme.definition(named: settings.themeLight) ?? Theme.globalDefinition(dark: false)
        lightColorButton.update(
            title: settings.themeLight,
            image: ThemePreviewImageRenderer.image(for: [lightDef])
        )

        if let summary = Theme.projectThemeOverrideSummary {
            overrideHintIcon.contentTintColor = Theme.cursor
            overrideHintLabel.textColor = Theme.secondaryForeground
            overrideHintLabel.stringValue = summaryText(summary)
            overrideHintRow.isHidden = false
        } else {
            overrideHintRow.isHidden = true
        }
        (overrideHintRow.superview?.superview?.superview as? SettingsSectionCardView)?.refreshVisibleDividers()

        tabsLayoutPopup.setEntries(
            TabsLayoutMode.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.tabsLayoutMode
        )
        shortPathToggle.update(isOn: settings.displayShortDirPath)
        sidebarFontSlider.setValue(settings.sidebarFontSize)

        windowOpacitySlider.setValue(settings.windowBackgroundOpacity)
        terminalOpacitySlider.setValue(settings.terminalBackgroundOpacity)
        visualEffectsCard.isHidden = settings.windowBackgroundOpacity >= 1
        visualAlphaSlider.setValue(settings.visualEffectAlpha)

        let masterOn = settings.soundEffectsEnabled
        masterSoundToggle.update(isOn: masterOn)
        for item in soundControls {
            let rowOn = settings[keyPath: item.keyPath]
            let soundName = settings[keyPath: item.nameKeyPath]
            item.button.update(title: SoundEffects.displayName(for: soundName), enabled: masterOn && rowOn)
            item.previewBtn.isEnabled = masterOn
            item.toggle.update(isOn: rowOn, enabled: masterOn)
        }

        resetButton.isEnabled = !Self.isUsingDefaults(settings)
        autoUpdateToggle.update(isOn: updater.automaticallyChecksForUpdates)
        checkUpdatesButton.isEnabled = updater.canCheckForUpdates
    }

    func reloadCustomThemes() {
        customThemesSection.reload()
        syncState()
    }

    static func isUsingDefaults(_ settings: AppSettings) -> Bool {
        settings.fontFamily.isEmpty
            && settings.fontSize == AppSettings.defaultFontSize
            && settings.sidebarFontSize == AppSettings.defaultSidebarFontSize
            && !settings.fontThicken
            && !settings.macosOptionAsAlt
            && !settings.showPaneHeaders
            && !settings.tabSwitcherSortByRecency
            && settings.useBundledChineseTerminalFont
            && settings.language == .system
            && settings.tabsLayoutMode == .elastic
            && settings.theme == .system
            && settings.themeDark == Theme.defaultDarkThemeName
            && settings.themeLight == Theme.defaultLightThemeName
            && settings.windowBackgroundOpacity == 1
            && settings.terminalBackgroundOpacity == 1
            && settings.visualEffectMaterial == "underWindowBackground"
            && settings.visualEffectBlendingMode == "behindWindow"
            && settings.visualEffectState == "followsApp"
            && settings.visualEffectAlpha == 1
            && !settings.wrapLines
            && settings.fileAutoSave == .off
            && settings.fileAutoSaveDelay == AppSettings.defaultAutoSaveDelay
            && settings.showEditorStatusBar
            && settings.editorThemeLight.isEmpty
            && settings.editorThemeDark.isEmpty
            && settings.displayFileSize
            && !settings.filesGitDecorations
            && settings.displayShortDirPath
            && settings.filesFontFamily.isEmpty
            && settings.filesFontSize == AppSettings.defaultFilesFontSize
            && !settings.restoreTerminalHistory
            && settings.directClickMovesCursor
            && settings.zshIdleTitleStyle == .minimal
            && settings.enableTerminalHelpBar
            && settings.packageManagerCommand == .auto
            && settings.localAIHeadlessProvider == .disabled
            && settings.aiBackend == .cli
            && settings.aiAPIProvider == .openAI
            && settings.aiAPIModels.isEmpty
            && settings.aiAPIBaseURLs.isEmpty
            && settings.aiAPIReasoningEfforts.isEmpty
            && settings.aiWritingLanguage == .english
            && settings.gitCommitMessageEmoji
            && settings.gitOperationMode == .simple
            && settings.customCodeEditorPaths.isEmpty
            && settings.customCLITools.isEmpty
            && settings.scriptRunnerJS == .auto
            && settings.scriptRunnerPython == .auto
            && settings.scriptRunnerGo == .auto
            && settings.scriptRunnerRust == .auto
            && settings.systemReachabilityInterval == .default
            && settings.soundEffectsEnabled
            && settings.commandSucceededSoundEnabled
            && settings.commandFailedSoundEnabled
            && settings.agentCompletedSoundEnabled
            && settings.agentBlockedSoundEnabled
            && settings.commandSucceededSoundName == "macOS/Glass"
            && settings.commandFailedSoundName == "macOS/Basso"
            && settings.agentCompletedSoundName == "macOS/Tink"
            && settings.agentBlockedSoundName == "macOS/Blow"
    }

    private func addCard(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func makeSoundRow(
        title: String,
        kind: SoundEffects.Kind,
        enabledKey: ReferenceWritableKeyPath<AppSettings, Bool>,
        nameKey: ReferenceWritableKeyPath<AppSettings, String>
    ) -> SettingsRowView {
        let menuBtn = SettingsMenuTriggerButton()
        menuBtn.widthAnchor.constraint(lessThanOrEqualToConstant: 180).isActive = true
        menuBtn.menuProvider = { [weak self] in
            guard let self else { return NSMenu() }
            let current = self.settings[keyPath: nameKey]
            let menu = NSMenu()
            for category in SoundEffects.categories {
                let sub = NSMenu()
                for sound in category.sounds {
                    let isSelected = current == sound.id || (category.id == "macOS" && current == sound.name)
                    sub.addItem(SettingsMenuBuilder.item(title: sound.name, checked: isSelected) { [weak self] in
                        self?.settings[keyPath: nameKey] = sound.id
                    })
                }
                menu.addItem(SettingsMenuBuilder.submenuItem(title: category.title, menu: sub))
            }
            return menu
        }

        let previewBtn = NSButton()
        previewBtn.bezelStyle = .regularSquare
        previewBtn.isBordered = false
        previewBtn.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: L10n.t("Play preview"))
        previewBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        previewBtn.contentTintColor = .secondaryLabelColor
        previewBtn.toolTip = L10n.t("Play preview")
        let trampoline = previewBtn.bindSettingsAction { [weak self] in
            guard let self else { return }
            SoundEffects.shared.preview(self.settings[keyPath: nameKey])
        }
        previewBtn.target = trampoline
        previewBtn.action = #selector(SettingsActionTrampoline.invoke)

        let toggle = SettingsToggleControl(isOn: settings[keyPath: enabledKey]) { [weak self] on in
            self?.settings[keyPath: enabledKey] = on
        }

        let trailing = NSStackView(views: [menuBtn, previewBtn, toggle.switchControl])
        trailing.orientation = .horizontal
        trailing.alignment = .centerY
        trailing.spacing = 10

        soundControls.append((kind, menuBtn, previewBtn, toggle, enabledKey, nameKey))
        return SettingsRowView(title: title, trailing: trailing)
    }

    private func summaryText(_ summary: ProjectThemeOverrideSummary) -> String {
        var parts: [String] = []
        if let dark = summary.darkOverride { parts.append(L10n.format("Dark = %@", dark)) }
        if let light = summary.lightOverride { parts.append(L10n.format("Light = %@", light)) }
        let themes = parts.joined(separator: ", ")
        if let name = summary.projectName, !name.isEmpty {
            return L10n.format("Project “%@” overrides colors: %@.", name, themes)
        }
        return L10n.format("Project overrides colors: %@.", themes)
    }

    @objc private func resetDefaultsTapped() { settings.resetToDefaults() }
    @objc private func checkUpdatesTapped() { updater.checkForUpdates() }
}

// MARK: - AI Page

@MainActor
final class NativeAISettingsPage: NSView, NSTextFieldDelegate {
    private let stack = NSStackView()
    private let settings = AppSettings.shared
    private let localAI = LocalAIRegistry.shared
    private let apiRegistry = AIAPIRegistry.shared

    private var backendPopup: SettingsPopUpControl<AIBackend>!
    private var localCLICard: SettingsSectionCardView!
    private var localProviderBtn = SettingsMenuTriggerButton()
    private let commandHintField = NSTextField()
    private var commandHintPill = NSView()
    private let localStatusLabel = NSTextField(wrappingLabelWithString: "")

    private var apiCard: SettingsSectionCardView!
    private var apiProviderPopup: SettingsPopUpControl<AIAPIProviderID>!
    private let modelField = NSTextField()
    private let baseURLField = NSTextField()
    private var reasoningPopup: SettingsPopUpControl<AIReasoningEffort>!
    private let apiKeyField = NSSecureTextField()
    private var saveKeyButton: NSButton!
    private let keychainBadge = NSImageView()
    private var deleteKeyButton: NSButton!
    private let apiStatusIcon = NSImageView()
    private let apiStatusLabel = NSTextField(wrappingLabelWithString: "")

    private var writingLanguagePopup: SettingsPopUpControl<AIWritingLanguage>!
    private var gitEmojiToggle: SettingsToggleControl!

    private var draftAPIKeys: [AIAPIProviderID: String] = [:]
    private var keyStatus: String?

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
        loadKeyForCurrentProvider()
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

        // 1. Backend
        let backendCard = SettingsSectionCardView(title: L10n.t("Backend"))
        backendPopup = SettingsPopUpControl<AIBackend>(
            entries: AIBackend.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.aiBackend
        ) { [weak self] backend in
            self?.settings.aiBackend = backend
        }
        backendCard.setRows([SettingsRowView(title: L10n.t("Type"), trailing: backendPopup.button)])
        addCard(backendCard)

        // 2a. Local CLI
        localCLICard = SettingsSectionCardView(title: L10n.t("Local CLI"))
        localCLICard.setRows([makeLocalCLIRow()])
        addCard(localCLICard)

        // 2b. AI API
        apiCard = SettingsSectionCardView(title: L10n.t("AI API"))
        apiProviderPopup = SettingsPopUpControl<AIAPIProviderID>(
            entries: AIAPIProviderID.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.aiAPIProvider
        ) { [weak self] provider in
            guard let self else { return }
            self.settings.aiAPIProvider = provider
            self.loadKeyForCurrentProvider()
        }

        configureAPITextField(modelField, width: 300)
        configureAPITextField(baseURLField, width: 300)
        reasoningPopup = SettingsPopUpControl<AIReasoningEffort>(
            entries: AIReasoningEffort.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.aiAPIReasoningEffort
        ) { [weak self] effort in
            self?.settings.aiAPIReasoningEffort = effort
        }

        apiKeyField.bezelStyle = .roundedBezel
        apiKeyField.delegate = self
        apiKeyField.translatesAutoresizingMaskIntoConstraints = false
        apiKeyField.widthAnchor.constraint(equalToConstant: 194).isActive = true
        // 避免 macOS 26+ ViewBridge SPCompletionListService 自动填充崩溃。
        apiKeyField.contentType = NSTextContentType(rawValue: "kero.apiKey.noAutofill")

        saveKeyButton = NSButton(title: L10n.t("Save"), target: self, action: #selector(saveKeyTapped))
        saveKeyButton.bezelStyle = .rounded
        saveKeyButton.controlSize = .small
        saveKeyButton.setContentHuggingPriority(.required, for: .horizontal)

        keychainBadge.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        keychainBadge.contentTintColor = .systemGreen
        keychainBadge.toolTip = L10n.t("Stored securely in macOS Keychain.")

        deleteKeyButton = NSButton()
        deleteKeyButton.bezelStyle = .regularSquare
        deleteKeyButton.isBordered = false
        deleteKeyButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: L10n.t("Remove API Key"))
        deleteKeyButton.contentTintColor = .secondaryLabelColor
        deleteKeyButton.toolTip = L10n.t("Remove API Key")
        deleteKeyButton.target = self
        deleteKeyButton.action = #selector(deleteKeyTapped)

        let apiKeyTrailing = NSStackView(views: [apiKeyField, saveKeyButton, keychainBadge, deleteKeyButton])
        apiKeyTrailing.orientation = .horizontal
        apiKeyTrailing.alignment = .centerY
        apiKeyTrailing.spacing = 8

        apiStatusIcon.setContentHuggingPriority(.required, for: .horizontal)
        apiStatusLabel.font = .systemFont(ofSize: 12)
        let statusRowStack = NSStackView(views: [apiStatusIcon, apiStatusLabel])
        statusRowStack.orientation = .horizontal
        statusRowStack.alignment = .top
        statusRowStack.spacing = 6

        apiCard.setRows([
            SettingsRowView(title: L10n.t("Provider"), trailing: apiProviderPopup.button),
            SettingsRowView(title: L10n.t("Model"), trailing: modelField),
            SettingsRowView(title: L10n.t("API base URL"), trailing: baseURLField),
            SettingsRowView(title: L10n.t("Reasoning Effort"), trailing: reasoningPopup.button),
            SettingsRowView(title: L10n.t("API Key"), trailing: apiKeyTrailing),
            SettingsRowView(customContent: statusRowStack),
        ])
        addCard(apiCard)

        // 3. Writing
        let writingCard = SettingsSectionCardView(title: L10n.t("Writing"))
        writingLanguagePopup = SettingsPopUpControl<AIWritingLanguage>(
            entries: AIWritingLanguage.allCases.map { .item(title: $0.nativeDisplayName, value: $0) },
            selected: settings.aiWritingLanguage
        ) { [weak self] lang in
            self?.settings.aiWritingLanguage = lang
        }
        gitEmojiToggle = SettingsToggleControl(isOn: settings.gitCommitMessageEmoji) { [weak self] on in
            self?.settings.gitCommitMessageEmoji = on
        }
        writingCard.setRows([
            SettingsRowView(title: L10n.t("Writing language"), trailing: writingLanguagePopup.button),
            SettingsRowView(title: L10n.t("Git Commit Message Emoji"), trailing: gitEmojiToggle.switchControl),
        ])
        addCard(writingCard)

        syncState()
    }

    func syncState() {
        backendPopup.setEntries(
            AIBackend.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.aiBackend
        )
        localCLICard.isHidden = settings.aiBackend != .cli
        apiCard.isHidden = settings.aiBackend != .api

        let providerTitle = localAI.selectedStatus?.pickerLabel ?? LocalAIProviderID.disabled.displayName
        localProviderBtn.update(title: providerTitle)
        if localAI.selectedProvider != .disabled {
            commandHintField.stringValue = localAI.selectedProvider.commandHint
            commandHintPill.isHidden = false
            localStatusLabel.isHidden = true
        } else {
            commandHintPill.isHidden = true
            localStatusLabel.stringValue = localAI.selectedProvider.commandHint
            localStatusLabel.isHidden = false
        }

        apiProviderPopup.setEntries(
            AIAPIProviderID.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.aiAPIProvider
        )
        if modelField.currentEditor() == nil {
            modelField.stringValue = settings.aiAPIModel
        }
        if baseURLField.currentEditor() == nil {
            baseURLField.stringValue = settings.aiAPIBaseURL
        }
        reasoningPopup.setEntries(
            AIReasoningEffort.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.aiAPIReasoningEffort
        )
        if apiKeyField.currentEditor() == nil {
            apiKeyField.stringValue = draftAPIKeys[settings.aiAPIProvider] ?? ""
        }
        let hasTypedKey = !apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        saveKeyButton.isEnabled = hasTypedKey
        keychainBadge.isHidden = !apiRegistry.hasAPIKey
        deleteKeyButton.isHidden = !apiRegistry.hasAPIKey

        if let keyStatus {
            apiStatusIcon.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
            apiStatusIcon.contentTintColor = .systemRed
            apiStatusLabel.textColor = .systemRed
            apiStatusLabel.stringValue = keyStatus
        } else {
            apiStatusIcon.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
            apiStatusIcon.contentTintColor = .secondaryLabelColor
            apiStatusLabel.textColor = .secondaryLabelColor
            apiStatusLabel.stringValue = L10n.t("Requests may include project context.")
        }

        writingLanguagePopup.setEntries(
            AIWritingLanguage.allCases.map { .item(title: $0.nativeDisplayName, value: $0) },
            selected: settings.aiWritingLanguage
        )
        gitEmojiToggle.update(isOn: settings.gitCommitMessageEmoji)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === modelField {
            settings.aiAPIModel = field.stringValue
        } else if field === baseURLField {
            settings.aiAPIBaseURL = field.stringValue
        } else if field === apiKeyField {
            draftAPIKeys[settings.aiAPIProvider] = field.stringValue
            saveKeyButton.isEnabled = !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func makeLocalCLIRow() -> SettingsRowView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 10
        container.translatesAutoresizingMaskIntoConstraints = false

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        let titleLabel = NSTextField(labelWithString: L10n.t("Provider"))
        titleLabel.font = .systemFont(ofSize: 13)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        localProviderBtn.menuProvider = { [weak self] in
            guard let self else { return NSMenu() }
            let menu = NSMenu()
            menu.autoenablesItems = false
            for status in self.localAI.allStatusesForPicker {
                menu.addItem(SettingsMenuBuilder.item(
                    title: status.pickerLabel,
                    checked: status.provider == self.localAI.selectedProvider,
                    enabled: status.isAvailable
                ) { [weak self] in
                    self?.localAI.selectedProvider = status.provider
                })
            }
            return menu
        }
        topRow.addArrangedSubview(titleLabel)
        topRow.addArrangedSubview(spacer)
        topRow.addArrangedSubview(localProviderBtn)
        container.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        commandHintPill = NSView()
        commandHintPill.wantsLayer = true
        commandHintPill.layer?.cornerRadius = 5
        commandHintPill.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        commandHintPill.translatesAutoresizingMaskIntoConstraints = false

        let termIcon = NSImageView(image: NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)!)
        termIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        termIcon.contentTintColor = .secondaryLabelColor
        termIcon.setContentHuggingPriority(.required, for: .horizontal)

        commandHintField.isEditable = false
        commandHintField.isSelectable = true
        commandHintField.isBordered = false
        commandHintField.isBezeled = false
        commandHintField.drawsBackground = false
        commandHintField.focusRingType = .none
        commandHintField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        commandHintField.textColor = .secondaryLabelColor
        commandHintField.maximumNumberOfLines = 1

        let pillStack = NSStackView(views: [termIcon, commandHintField])
        pillStack.orientation = .horizontal
        pillStack.alignment = .centerY
        pillStack.spacing = 6
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        commandHintPill.addSubview(pillStack)
        NSLayoutConstraint.activate([
            pillStack.topAnchor.constraint(equalTo: commandHintPill.topAnchor, constant: 4),
            pillStack.bottomAnchor.constraint(equalTo: commandHintPill.bottomAnchor, constant: -4),
            pillStack.leadingAnchor.constraint(equalTo: commandHintPill.leadingAnchor, constant: 8),
            pillStack.trailingAnchor.constraint(equalTo: commandHintPill.trailingAnchor, constant: -8),
        ])

        let refreshBtn = NSButton(title: L10n.t("Refresh"), target: self, action: #selector(refreshLocalAITapped))
        refreshBtn.bezelStyle = .rounded
        refreshBtn.controlSize = .small

        let cmdRow = NSStackView()
        cmdRow.orientation = .horizontal
        cmdRow.alignment = .centerY
        cmdRow.spacing = 8
        let cmdSpacer = NSView()
        cmdSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        cmdRow.addArrangedSubview(commandHintPill)
        cmdRow.addArrangedSubview(cmdSpacer)
        cmdRow.addArrangedSubview(refreshBtn)
        container.addArrangedSubview(cmdRow)
        cmdRow.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        localStatusLabel.font = .systemFont(ofSize: 12)
        localStatusLabel.textColor = .secondaryLabelColor
        container.addArrangedSubview(localStatusLabel)

        return SettingsRowView(customContent: container)
    }

    private func configureAPITextField(_ field: NSTextField, width: CGFloat) {
        field.bezelStyle = .roundedBezel
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    private func addCard(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func loadKeyForCurrentProvider() {
        let provider = settings.aiAPIProvider
        if let draft = draftAPIKeys[provider] {
            apiKeyField.stringValue = draft
            keyStatus = nil
            apiRegistry.recordKeyState(draft, for: provider)
        } else {
            do {
                let loaded = try AIAPIKeyStore.load(for: provider)
                apiKeyField.stringValue = loaded
                draftAPIKeys[provider] = loaded
                keyStatus = nil
                apiRegistry.recordKeyState(loaded, for: provider)
            } catch {
                apiKeyField.stringValue = ""
                draftAPIKeys[provider] = ""
                keyStatus = error.localizedDescription
                apiRegistry.recordKeychainError(error, for: provider)
            }
        }
        syncState()
    }

    @objc private func refreshLocalAITapped() {
        localAI.refresh()
        syncState()
    }

    @objc private func saveKeyTapped() {
        let provider = settings.aiAPIProvider
        let raw = apiKeyField.stringValue
        do {
            try AIAPIKeyStore.save(raw, for: provider)
            draftAPIKeys[provider] = raw
            keyStatus = nil
            apiRegistry.recordKeyState(raw, for: provider)
        } catch {
            keyStatus = error.localizedDescription
            apiRegistry.recordKeychainError(error, for: provider)
        }
        syncState()
    }

    @objc private func deleteKeyTapped() {
        let provider = settings.aiAPIProvider
        do {
            try AIAPIKeyStore.delete(for: provider)
            apiKeyField.stringValue = ""
            draftAPIKeys[provider] = ""
            keyStatus = nil
            apiRegistry.recordKeyState("", for: provider)
        } catch {
            keyStatus = error.localizedDescription
            apiRegistry.recordKeychainError(error, for: provider)
        }
        syncState()
    }
}

// MARK: - Terminal Page

@MainActor
final class NativeTerminalSettingsPage: NSView {
    private let stack = NSStackView()
    private let settings = AppSettings.shared
    private let families = TerminalFont.selectableFamilies()

    private var familyPopup: SettingsPopUpControl<String>!
    private var fontSizeSlider: SettingsSliderRowControl!
    private var cjkToggle: SettingsToggleControl!
    private var thickenToggle: SettingsToggleControl!
    private let previewView = FontThickenPreviewNSView()

    private var paneHeadersToggle: SettingsToggleControl!
    private var recencyToggle: SettingsToggleControl!
    private var directClickToggle: SettingsToggleControl!
    private var optionAltToggle: SettingsToggleControl!
    private var idleTitlePopup: SettingsPopUpControl<ZshIdleTitleStyle>!
    private var helpBarToggle: SettingsToggleControl!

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
            .item(title: "\(TerminalFont.bundledFamily) \(L10n.t("(Bundled)"))", value: ""),
            .separator,
        ]
        fontEntries.append(contentsOf: families.dropFirst().map { .item(title: $0, value: $0) })

        familyPopup = SettingsPopUpControl<String>(entries: fontEntries, selected: settings.fontFamily) { [weak self] fam in
            self?.settings.fontFamily = fam
        }
        fontSizeSlider = SettingsSliderRowControl(
            title: L10n.t("Size"),
            value: settings.fontSize,
            range: AppSettings.fontSizeRange,
            step: 1,
            valueWidth: 42,
            includeStepper: true,
            formatter: { "\(Int($0.rounded())) pt" },
            onChange: { [weak self] val in
                self?.settings.fontSize = val
            }
        )
        cjkToggle = SettingsToggleControl(isOn: settings.useBundledChineseTerminalFont) { [weak self] on in
            self?.settings.useBundledChineseTerminalFont = on
        }
        thickenToggle = SettingsToggleControl(isOn: settings.fontThicken) { [weak self] on in
            self?.settings.fontThicken = on
        }
        fontCard.setRows([
            SettingsRowView(title: L10n.t("Family"), trailing: familyPopup.button),
            SettingsRowView(customContent: fontSizeSlider),
            SettingsRowView(
                title: L10n.t("Use bundled Chinese terminal font"),
                description: L10n.t("Source Han Sans CN VF Mono1200 is used as the terminal CJK fallback."),
                trailing: cjkToggle.switchControl
            ),
            SettingsRowView(
                title: L10n.t("Thicken font strokes"),
                description: L10n.t("Renders terminal text with slightly heavier strokes."),
                trailing: thickenToggle.switchControl
            ),
        ])
        addCard(fontCard)

        // 2. Preview
        let previewCard = SettingsSectionCardView(title: L10n.t("Preview"))
        previewCard.setRows([SettingsRowView(customContent: previewView)])
        addCard(previewCard)

        // 3. Features
        let featuresCard = SettingsSectionCardView(title: L10n.t("Features"))
        paneHeadersToggle = SettingsToggleControl(isOn: settings.showPaneHeaders) { [weak self] on in
            self?.settings.showPaneHeaders = on
        }
        recencyToggle = SettingsToggleControl(isOn: settings.tabSwitcherSortByRecency) { [weak self] on in
            self?.settings.tabSwitcherSortByRecency = on
        }
        directClickToggle = SettingsToggleControl(isOn: settings.directClickMovesCursor) { [weak self] on in
            self?.settings.directClickMovesCursor = on
        }
        optionAltToggle = SettingsToggleControl(isOn: settings.macosOptionAsAlt) { [weak self] on in
            self?.settings.macosOptionAsAlt = on
        }
        idleTitlePopup = SettingsPopUpControl<ZshIdleTitleStyle>(
            entries: ZshIdleTitleStyle.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.zshIdleTitleStyle
        ) { [weak self] style in
            self?.settings.zshIdleTitleStyle = style
        }
        helpBarToggle = SettingsToggleControl(isOn: settings.enableTerminalHelpBar) { [weak self] on in
            self?.settings.enableTerminalHelpBar = on
        }

        featuresCard.setRows([
            SettingsRowView(
                title: L10n.t("Show pane headers in split layouts"),
                description: L10n.t("Displays live title headers and split/close controls on individual panes when split."),
                trailing: paneHeadersToggle.switchControl
            ),
            SettingsRowView(
                title: L10n.t("Tab Switcher Sort by Recently"),
                description: L10n.t("Orders the Ctrl-Tab switcher cards by most recently used tab first."),
                trailing: recencyToggle.switchControl
            ),
            SettingsRowView(
                title: L10n.t("Move cursor with direct click"),
                description: L10n.t("Cursor as naturally as in a text editor."),
                trailing: directClickToggle.switchControl
            ),
            SettingsRowView(
                title: L10n.t("Use Option as Alt/Meta"),
                description: L10n.t("Sends Option-key combinations to terminal programs as Meta shortcuts instead of macOS text input."),
                trailing: optionAltToggle.switchControl
            ),
            SettingsRowView(
                title: L10n.t("Custom Idle Tab Title"),
                description: L10n.t("Zsh controlled tab title setting ($ZSH_THEME_TERM_TITLE_IDLE)"),
                trailing: idleTitlePopup.button
            ),
            SettingsRowView(
                title: L10n.t("Enable Terminal help bar"),
                description: L10n.t("Shows context-sensitive action bars at the bottom of the terminal, such as Vi editing controls."),
                trailing: helpBarToggle.switchControl
            ),
        ])
        addCard(featuresCard)

        syncState()
    }

    func syncState() {
        var fontEntries: [SettingsPopUpControl<String>.Entry] = [
            .item(title: "\(TerminalFont.bundledFamily) \(L10n.t("(Bundled)"))", value: ""),
            .separator,
        ]
        fontEntries.append(contentsOf: families.dropFirst().map { .item(title: $0, value: $0) })
        familyPopup.setEntries(fontEntries, selected: settings.fontFamily)

        fontSizeSlider.setValue(settings.fontSize)
        cjkToggle.update(isOn: settings.useBundledChineseTerminalFont)
        thickenToggle.update(isOn: settings.fontThicken)

        let previewFont = TerminalFont.resolve(
            family: settings.fontFamily,
            size: CGFloat(settings.fontSize),
            useBundledChineseFallback: settings.useBundledChineseTerminalFont,
            thicken: settings.fontThicken
        )
        previewView.update(font: previewFont, thicken: settings.fontThicken)

        paneHeadersToggle.update(isOn: settings.showPaneHeaders)
        recencyToggle.update(isOn: settings.tabSwitcherSortByRecency)
        directClickToggle.update(isOn: settings.directClickMovesCursor)
        optionAltToggle.update(isOn: settings.macosOptionAsAlt)
        idleTitlePopup.setEntries(
            ZshIdleTitleStyle.allCases.map { .item(title: $0.displayName, value: $0) },
            selected: settings.zshIdleTitleStyle
        )
        helpBarToggle.update(isOn: settings.enableTerminalHelpBar)
    }

    private func addCard(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}

/// 通过 CoreText 字形平滑设置精确预览 Ghostty font-thicken 效果。
@MainActor
private final class FontThickenPreviewNSView: NSView {
    private var font: NSFont = .systemFont(ofSize: 13)
    private var thicken = false

    override var isFlipped: Bool { true }

    func update(font: NSFont, thicken: Bool) {
        if self.font != font || self.thicken != thicken {
            self.font = font
            self.thicken = thicken
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setShouldSmoothFonts(thicken)

        let boldFont = TerminalFont.resolve(
            family: font.familyName ?? "",
            size: font.pointSize,
            useBundledChineseFallback: true,
            thicken: true
        )

        let lineItems: [(String, NSFont)] = [
            ("Qjiao ❯ echo \"the quick brown fox\" 0O 1lI", font),
            ("❯ main ❯ ~/dev/qjiao ⚡ 📦 ⌘", font),
            ("bold — permission denied (os error 13)", boldFont),
            ("┌────┬──────────────┬──────────┬────────────┐", font),
            ("│ ID │ Name         │ 状态     │ Description│", font),
            ("├────┼──────────────┼──────────┼────────────┤", font),
            ("│ 06 │ 青椒         │ 测试中   │ Testing    │", font),
            ("└────┴──────────────┴──────────┴────────────┘", font)
        ]

        let lineHeight = max(font.pointSize * 1.35, 16)
        var y: CGFloat = 8

        for (text, lineFont) in lineItems {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: lineFont,
                .foregroundColor: NSColor.labelColor
            ]
            NSAttributedString(string: text, attributes: attrs).draw(at: NSPoint(x: 8, y: y))
            y += lineHeight
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 155)
    }
}
