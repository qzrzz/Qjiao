//
//  NativeSettingsView.swift
//  kero
//
//  设置窗口（Cmd+,）的纯原生 AppKit 根视图，替代 SwiftUI SettingsView + NSHostingView。
//

import AppKit
import Combine
import Foundation

/// 设置窗口左侧分类导航条目。
enum SettingsSection: CaseIterable, Identifiable, Hashable {
    case general
    case ai
    case terminal
    case editor
    case project
    case files
    case git
    case about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: return L10n.t("General")
        case .ai: return L10n.t("AI")
        case .terminal: return L10n.t("Terminal")
        case .editor: return L10n.t("Editor")
        case .project: return L10n.t("Project")
        case .files: return L10n.t("Files")
        case .git: return L10n.t("Git")
        case .about: return L10n.t("About")
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .ai: return "sparkles"
        case .terminal: return "terminal"
        case .editor: return "text.cursor"
        case .project: return "shippingbox"
        case .files: return "folder"
        case .git: return "arrow.triangle.branch"
        case .about: return "info.circle"
        }
    }
}

/// 原生 AppKit 设置窗口主容器：左侧毛玻璃分类导航 + 底部身份卡，右侧顶栏与可滚动分页内容。
@MainActor
final class NativeSettingsView: NSView {
    private static let sidebarWidth: CGFloat = 176
    private static let titlebarHeight: CGFloat = 48

    private(set) var selectedSection: SettingsSection = .general

    private let sidebarBackdrop = NSVisualEffectView()
    private let sidebarTintOverlay = NSView()
    private var navButtons: [(SettingsSection, SettingsSidebarNavButton)] = []

    private var versionButton: SettingsHoverTooltipButton!
    private var websiteButton: SettingsHoverTooltipButton!

    private let titleIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let titleBottomLine = NSView()

    private let contentScroll = NSScrollView()
    private let pageContainer = SettingsFlippedView()
    private let rightPane = NSView()

    let generalPage = NativeGeneralSettingsPage()
    let aiPage = NativeAISettingsPage()
    let terminalPage = NativeTerminalSettingsPage()
    let editorPage = NativeEditorSettingsPage()
    let projectPage = NativeProjectSettingsPage()
    let filesPage = NativeFilesSettingsPage()
    let gitPage = NativeGitSettingsPage()
    let aboutPage = NativeAboutSettingsPage()

    private var activePage: NSView?
    private var lastObservedLanguage: AppLanguage = L10n.shared.language
    private var cancellables: Set<AnyCancellable> = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        buildLayout()
        subscribeState()
        selectSection(.general)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func selectSection(_ section: SettingsSection) {
        selectedSection = section
        updateSidebarAndHeader()

        activePage?.removeFromSuperview()
        let nextPage = pageView(for: section)
        activePage = nextPage
        pageContainer.addSubview(nextPage)
        NSLayoutConstraint.activate([
            nextPage.topAnchor.constraint(equalTo: pageContainer.topAnchor, constant: 18),
            nextPage.bottomAnchor.constraint(equalTo: pageContainer.bottomAnchor, constant: -24),
            nextPage.leadingAnchor.constraint(equalTo: pageContainer.leadingAnchor, constant: 24),
            nextPage.trailingAnchor.constraint(equalTo: pageContainer.trailingAnchor, constant: -24),
        ])
        syncActivePage()
        contentScroll.contentView.scroll(to: .zero)
        contentScroll.reflectScrolledClipView(contentScroll.contentView)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    private func buildLayout() {
        // 左侧边栏：毛玻璃通顶至红绿灯下方，叠加淡背景染色。
        let sidebarContainer = NSView()
        sidebarContainer.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.widthAnchor.constraint(equalToConstant: Self.sidebarWidth).isActive = true

        sidebarBackdrop.material = .sidebar
        sidebarBackdrop.blendingMode = .behindWindow
        sidebarBackdrop.state = .followsWindowActiveState
        sidebarBackdrop.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(sidebarBackdrop)

        sidebarTintOverlay.wantsLayer = true
        sidebarTintOverlay.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(sidebarTintOverlay)

        let sidebarTopDrag = WindowDragNSView(frame: .zero)
        sidebarTopDrag.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(sidebarTopDrag)

        let navStack = NSStackView()
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = 2
        navStack.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(navStack)

        for section in SettingsSection.allCases {
            let btn = SettingsSidebarNavButton(title: section.title, symbolName: section.systemImage) { [weak self] in
                self?.selectSection(section)
            }
            navButtons.append((section, btn))
            navStack.addArrangedSubview(btn)
            btn.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
        }

        let appCard = buildSidebarAppCard()
        sidebarContainer.addSubview(appCard)

        NSLayoutConstraint.activate([
            sidebarBackdrop.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            sidebarBackdrop.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor),
            sidebarBackdrop.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            sidebarBackdrop.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),

            sidebarTintOverlay.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            sidebarTintOverlay.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor),
            sidebarTintOverlay.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            sidebarTintOverlay.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),

            sidebarTopDrag.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            sidebarTopDrag.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            sidebarTopDrag.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            sidebarTopDrag.heightAnchor.constraint(equalToConstant: Self.titlebarHeight),

            navStack.topAnchor.constraint(equalTo: sidebarTopDrag.bottomAnchor, constant: 8),
            navStack.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor, constant: 8),
            navStack.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor, constant: -8),

            appCard.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor, constant: 8),
            appCard.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor, constant: -8),
            appCard.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor, constant: -10),
        ])

        // 垂直分割线
        let verticalDivider = NSBox()
        verticalDivider.boxType = .separator
        verticalDivider.translatesAutoresizingMaskIntoConstraints = false

        // 右侧面板：48pt 顶栏 + NSScrollView 内容
        rightPane.wantsLayer = true
        rightPane.translatesAutoresizingMaskIntoConstraints = false

        let titleBar = NSView()
        titleBar.translatesAutoresizingMaskIntoConstraints = false
        let titleDrag = WindowDragNSView(frame: .zero)
        titleDrag.translatesAutoresizingMaskIntoConstraints = false
        titleBar.addSubview(titleDrag)

        titleIconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        titleIconView.contentTintColor = .secondaryLabelColor
        titleIconView.translatesAutoresizingMaskIntoConstraints = false
        titleBar.addSubview(titleIconView)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleBar.addSubview(titleLabel)

        titleBottomLine.wantsLayer = true
        titleBottomLine.translatesAutoresizingMaskIntoConstraints = false
        titleBar.addSubview(titleBottomLine)

        NSLayoutConstraint.activate([
            titleBar.heightAnchor.constraint(equalToConstant: Self.titlebarHeight),
            titleDrag.topAnchor.constraint(equalTo: titleBar.topAnchor),
            titleDrag.bottomAnchor.constraint(equalTo: titleBar.bottomAnchor),
            titleDrag.leadingAnchor.constraint(equalTo: titleBar.leadingAnchor),
            titleDrag.trailingAnchor.constraint(equalTo: titleBar.trailingAnchor),

            titleIconView.leadingAnchor.constraint(equalTo: titleBar.leadingAnchor, constant: 20),
            titleIconView.centerYAnchor.constraint(equalTo: titleBar.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: titleIconView.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: titleBar.trailingAnchor, constant: -20),
            titleLabel.centerYAnchor.constraint(equalTo: titleBar.centerYAnchor),

            titleBottomLine.leadingAnchor.constraint(equalTo: titleBar.leadingAnchor),
            titleBottomLine.trailingAnchor.constraint(equalTo: titleBar.trailingAnchor),
            titleBottomLine.bottomAnchor.constraint(equalTo: titleBar.bottomAnchor),
            titleBottomLine.heightAnchor.constraint(equalToConstant: 1),
        ])

        contentScroll.translatesAutoresizingMaskIntoConstraints = false
        contentScroll.drawsBackground = false
        contentScroll.hasVerticalScroller = true
        contentScroll.hasHorizontalScroller = false
        contentScroll.automaticallyAdjustsContentInsets = false
        contentScroll.documentView = pageContainer
        pageContainer.translatesAutoresizingMaskIntoConstraints = false

        rightPane.addSubview(titleBar)
        rightPane.addSubview(contentScroll)

        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: rightPane.topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),

            contentScroll.topAnchor.constraint(equalTo: titleBar.bottomAnchor),
            contentScroll.bottomAnchor.constraint(equalTo: rightPane.bottomAnchor),
            contentScroll.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            contentScroll.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),

            pageContainer.widthAnchor.constraint(equalTo: contentScroll.contentView.widthAnchor),
        ])

        addSubview(sidebarContainer)
        addSubview(verticalDivider)
        addSubview(rightPane)

        let minSize = QjiaoWindowCoordinator.settingsSize
        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: minSize.width),
            heightAnchor.constraint(greaterThanOrEqualToConstant: minSize.height),

            sidebarContainer.topAnchor.constraint(equalTo: topAnchor),
            sidebarContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            sidebarContainer.leadingAnchor.constraint(equalTo: leadingAnchor),

            verticalDivider.topAnchor.constraint(equalTo: topAnchor),
            verticalDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
            verticalDivider.leadingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            verticalDivider.widthAnchor.constraint(equalToConstant: 1),

            rightPane.topAnchor.constraint(equalTo: topAnchor),
            rightPane.bottomAnchor.constraint(equalTo: bottomAnchor),
            rightPane.leadingAnchor.constraint(equalTo: verticalDivider.trailingAnchor),
            rightPane.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        applyAppearanceColors()
    }

    private func buildSidebarAppCard() -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 10
        card.layer?.cornerCurve = .continuous
        card.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView(image: NSApplication.shared.applicationIconImage)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),
        ])

        let appNameLabel = NSTextField(labelWithString: "Qjiao")
        appNameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        appNameLabel.lineBreakMode = .byTruncatingTail
        appNameLabel.maximumNumberOfLines = 1

        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        versionButton = SettingsHoverTooltipButton(
            text: "v\(appVersion)",
            cornerRadius: 4,
            horizontalPadding: 4,
            verticalPadding: 2,
            tooltip: L10n.t("Check for Updates…")
        ) {
            if Updater.shared.canCheckForUpdates {
                Updater.shared.checkForUpdates()
            }
        }

        let nameStack = NSStackView(views: [appNameLabel, versionButton])
        nameStack.orientation = .vertical
        nameStack.alignment = .leading
        nameStack.spacing = 1

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        websiteButton = SettingsHoverTooltipButton(
            symbolName: "globe",
            cornerRadius: 6,
            fixedSize: NSSize(width: 26, height: 26),
            tooltip: L10n.t("Qjiao Website")
        ) {
            if let url = URL(string: "https://qzrzz.github.io/Qjiao") {
                NSWorkspace.shared.open(url)
            }
        }

        let row = NSStackView(views: [iconView, nameStack, spacer, websiteButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -9),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
        ])
        return card
    }

    private func subscribeState() {
        let onSync: @MainActor () -> Void = { [weak self] in
            self?.handleExternalStateChange()
        }

        AppSettings.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in DispatchQueue.main.async { onSync() } }
            .store(in: &cancellables)

        Updater.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in DispatchQueue.main.async { onSync() } }
            .store(in: &cancellables)

        Theme.changes.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in DispatchQueue.main.async { onSync() } }
            .store(in: &cancellables)

        LocalAIRegistry.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in DispatchQueue.main.async { onSync() } }
            .store(in: &cancellables)

        AIAPIRegistry.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in DispatchQueue.main.async { onSync() } }
            .store(in: &cancellables)

        CustomThemeStore.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.generalPage.reloadCustomThemes()
                }
            }
            .store(in: &cancellables)

        L10n.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.handleLanguageChangeIfNeeded()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.editorPage.syncState()
            }
            .store(in: &cancellables)
    }

    private func handleLanguageChangeIfNeeded() {
        let current = L10n.shared.language
        guard current != lastObservedLanguage else {
            syncActivePage()
            return
        }
        lastObservedLanguage = current
        rebuildAllForLocalization()
    }

    /// 供测试或语言变更立即重建全部本地化文案，不改变当前选中的分类与滚动位置。
    func rebuildAllForLocalization() {
        updateSidebarAndHeader()
        let savedOrigin = contentScroll.contentView.bounds.origin
        generalPage.rebuildAll()
        aiPage.rebuildAll()
        terminalPage.rebuildAll()
        editorPage.rebuildAll()
        projectPage.rebuildAll()
        filesPage.rebuildAll()
        gitPage.rebuildAll()
        aboutPage.rebuildAll()
        contentScroll.contentView.scroll(to: savedOrigin)
        contentScroll.reflectScrolledClipView(contentScroll.contentView)
    }

    private func handleExternalStateChange() {
        if L10n.shared.language != lastObservedLanguage {
            handleLanguageChangeIfNeeded()
            return
        }
        syncActivePage()
    }

    private func updateSidebarAndHeader() {
        for (section, button) in navButtons {
            button.update(title: section.title, symbolName: section.systemImage, selected: section == selectedSection)
        }
        titleIconView.image = NSImage(systemSymbolName: selectedSection.systemImage, accessibilityDescription: nil)
        titleLabel.stringValue = selectedSection.title
        versionButton.update(tooltip: L10n.t("Check for Updates…"))
        websiteButton.update(tooltip: L10n.t("Qjiao Website"))
    }

    private func syncActivePage() {
        switch selectedSection {
        case .general: generalPage.syncState()
        case .ai: aiPage.syncState()
        case .terminal: terminalPage.syncState()
        case .editor: editorPage.syncState()
        case .project: projectPage.syncState()
        case .files: filesPage.syncState()
        case .git: gitPage.syncState()
        case .about: break
        }
    }

    private func pageView(for section: SettingsSection) -> NSView {
        switch section {
        case .general: return generalPage
        case .ai: return aiPage
        case .terminal: return terminalPage
        case .editor: return editorPage
        case .project: return projectPage
        case .files: return filesPage
        case .git: return gitPage
        case .about: return aboutPage
        }
    }

    private func applyAppearanceColors() {
        sidebarTintOverlay.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.35).cgColor
        rightPane.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        titleBottomLine.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
    }
}
