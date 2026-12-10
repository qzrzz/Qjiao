import AppKit

/// 右侧 Project 面板 PACKAGE 分组内容：包名复制、仓库链接、行内版本号编辑、SemVer 递增与 Git Tag。
final class NativeProjectPackageView: NSView, NSTextFieldDelegate {
    private let appIcon = NativeTerminalAppIconView()
    private let fallbackIcon = NativeProjectIconPreview()
    private let nameLabel = NSTextField(labelWithString: "")
    private let copyNameButton = NativeSidebarButton()
    private let repoButton = NativeSidebarButton()

    private let versionBox = NSView()
    private let vPrefix = NSTextField(labelWithString: "v")
    private let versionField = NSTextField()
    private let versionSegmented = NSView()
    private let plusButton = NativeSidebarButton()
    private let sep1 = NSView()
    private let minusButton = NativeSidebarButton()
    private let sep2 = NSView()
    private let menuButton = NativeSidebarButton()

    private var info: SidebarProbe.PackageInfo?
    private var rootPath = ""
    private var versionBaseline = ""
    private var isVersionDirty = false
    private var isUpdatingVersion = false
    private var isCancelling = false
    private var hoverVersionBox = false
    private var boxTracking: NSTrackingArea?
    private var activeObserver: NSObjectProtocol?

    var onVersionUpdated: () -> Void = {}

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        nameLabel.usesSingleLineMode = true
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isSelectable = true

        versionBox.wantsLayer = true
        versionBox.layer?.cornerRadius = 4
        vPrefix.isEditable = false
        vPrefix.usesSingleLineMode = true
        versionField.isEditable = true
        versionField.isSelectable = true
        versionField.isBordered = false
        versionField.isBezeled = false
        versionField.drawsBackground = false
        versionField.focusRingType = .none
        versionField.usesSingleLineMode = true
        versionField.placeholderString = "0.0.0"
        versionField.delegate = self

        versionSegmented.wantsLayer = true
        versionSegmented.layer?.cornerRadius = 4
        sep1.wantsLayer = true
        sep2.wantsLayer = true

        copyNameButton.onInvoke = { [weak self] in
            guard let name = self?.info?.name, !name.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(name, forType: .string)
        }
        repoButton.onInvoke = { [weak self] in
            guard let raw = self?.info?.repositoryUrl, !raw.isEmpty, let url = URL(string: raw) else { return }
            NSWorkspace.shared.open(url)
        }
        plusButton.onInvoke = { [weak self] in
            guard let self else { return }
            applyVersion(SidebarProbe.bumpVersion(currentDisplayVersion))
        }
        minusButton.onInvoke = { [weak self] in
            guard let self else { return }
            applyVersion(SidebarProbe.decrementVersion(currentDisplayVersion))
        }
        menuButton.onInvoke = { [weak self] in
            guard let self else { return }
            makeVersionMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: menuButton.bounds.height + 2), in: menuButton)
        }
        menuButton.onMenu = { [weak self] in self?.makeVersionMenu() }

        [vPrefix, versionField].forEach(versionBox.addSubview)
        [plusButton, sep1, minusButton, sep2, menuButton].forEach(versionSegmented.addSubview)
        [appIcon, fallbackIcon, nameLabel, copyNameButton, repoButton, versionBox, versionSegmented].forEach(addSubview)

        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncDraftFromInfo() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }

    static func preferredHeight(for info: SidebarProbe.PackageInfo) -> CGFloat {
        info.version != nil ? 52 : 26
    }

    func configure(info: SidebarProbe.PackageInfo, rootPath: String, onVersionUpdated: @escaping () -> Void) {
        let rootChanged = self.rootPath != rootPath
        let oldVersion = self.info?.version
        self.info = info
        self.rootPath = rootPath
        self.onVersionUpdated = onVersionUpdated
        if rootChanged && versionField.currentEditor() != nil {
            versionField.abortEditing()
        }

        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let pmInfo = SidebarProbe.detectPackageManager(
            directory: rootPath,
            globalSetting: AppSettings.shared.packageManagerCommand.rawValue
        )
        let source: TerminalAppIconSource? = info.manifest == .mygoJSON
            ? TerminalAppIconCatalog.shared.source(forProcessNames: ["go", "mygo"])
            : TerminalAppIconCatalog.shared.source(forProcessNames: [pmInfo.name, "npm"])
        if let source {
            appIcon.isHidden = false
            fallbackIcon.isHidden = true
            appIcon.configure(source: source, size: 14, isSelected: false, isDark: dark)
        } else {
            appIcon.isHidden = true
            fallbackIcon.isHidden = false
            let preset: ProjectPresetIcon = .bundled(info.manifest == .mygoJSON ? "bxl-go-lang.svg" : "bxl-npm.svg")
            fallbackIcon.configure(.preset(preset), size: 14, tint: Theme.secondaryForeground)
        }

        let secondaryFont = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.secondarySize, weight: .regular)
        let monoFont = NSFont.monospacedSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)

        if let name = info.name, !name.isEmpty {
            nameLabel.stringValue = name
            nameLabel.textColor = Theme.secondaryForeground
            copyNameButton.isHidden = false
            copyNameButton.configure("doc.on.doc", label: L10n.format("Copy package name (%@)", name))
        } else {
            nameLabel.stringValue = info.manifest.fileName
            nameLabel.textColor = .tertiaryLabelColor
            copyNameButton.isHidden = true
        }
        nameLabel.font = secondaryFont

        if let repoUrl = info.repositoryUrl, !repoUrl.isEmpty, URL(string: repoUrl) != nil {
            repoButton.isHidden = false
            repoButton.configure("link", label: L10n.format("Open Repository: %@", repoUrl))
        } else {
            repoButton.isHidden = true
        }

        let hasVersion = info.version != nil
        versionBox.isHidden = !hasVersion
        versionSegmented.isHidden = !hasVersion
        if hasVersion {
            vPrefix.font = monoFont
            vPrefix.textColor = Theme.secondaryForeground
            versionField.font = monoFont
            versionField.textColor = Theme.secondaryForeground
            versionField.setAccessibilityLabel(L10n.t("Version"))
            if rootChanged || oldVersion != info.version {
                handleInfoVersionChanged()
            } else {
                syncDraftFromInfo()
            }
            let targetVer = currentDisplayVersion
            plusButton.configure("plus", label: L10n.format("Bump version to %@", SidebarProbe.bumpVersion(targetVer)))
            plusButton.image = plusButton.image?.withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
            minusButton.configure("minus", label: L10n.format("Decrement version to %@", SidebarProbe.decrementVersion(targetVer)))
            minusButton.image = minusButton.image?.withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
            menuButton.configure("chevron.down", label: L10n.t("Version Options"))
            menuButton.image = menuButton.image?.withSymbolConfiguration(.init(pointSize: 8, weight: .bold))
        }

        refreshAppearance()
        needsLayout = true
    }

    static func makeHeaderMoreMenu(
        info: SidebarProbe.PackageInfo,
        rootPath: String,
        manager: TerminalManager,
        openManifest: @escaping () -> Void
    ) -> NSMenu {
        let menu = NSMenu()
        let openTitle = info.manifest == .mygoJSON ? L10n.t("Open mygo.json") : L10n.t("Open package.json")
        menu.addItem(NativeMenuAction.item(title: openTitle, action: openManifest))
        menu.addItem(.separator())

        if info.manifest == .mygoJSON {
            for command in ["go tool mygo dev", "go tool mygo build", "go tool mygo doctor"] {
                menu.addItem(NativeMenuAction.item(title: command) { [weak manager] in
                    manager?.runRawCommand(command, title: command, directory: rootPath)
                })
            }
        } else {
            let pmInfo = SidebarProbe.detectPackageManager(
                directory: rootPath,
                globalSetting: AppSettings.shared.packageManagerCommand.rawValue
            )
            for cmd in [pmInfo.installCommand, pmInfo.publishCommand, pmInfo.updateCommand] {
                menu.addItem(NativeMenuAction.item(title: cmd) { [weak manager] in
                    manager?.runRawCommand(cmd, title: cmd, directory: rootPath)
                })
            }
            menu.addItem(.separator())
            menu.addItem(NativeMenuAction.item(title: L10n.t("Update  Deps (npx taze)")) { [weak manager] in
                manager?.runRawCommand("npx taze", title: L10n.t("npx taze"), directory: rootPath)
            })
        }
        return menu
    }

    private func makeVersionMenu() -> NSMenu {
        let menu = NSMenu()
        let targetVer = currentDisplayVersion
        let parsed = SidebarProbe.parseSemVer(targetVer)
        let tagVersion = targetVer.lowercased().hasPrefix("v") ? targetVer : "v\(targetVer)"
        menu.addItem(NativeMenuAction.item(title: "+ MAJOR ( \(parsed.major) )") { [weak self] in
            self?.applyVersion(parsed.major)
        })
        menu.addItem(NativeMenuAction.item(title: "+ MINOR ( \(parsed.minor) )") { [weak self] in
            self?.applyVersion(parsed.minor)
        })
        menu.addItem(NativeMenuAction.item(title: "+ PATCH ( \(parsed.patch) )") { [weak self] in
            self?.applyVersion(parsed.patch)
        })
        menu.addItem(.separator())
        let root = rootPath
        menu.addItem(NativeMenuAction.item(title: "Git tag \(tagVersion)") {
            SidebarProbe.createGitTag(directory: root, tagName: tagVersion)
        })
        return menu
    }

    private var currentDisplayVersion: String {
        let draft = versionField.currentEditor()?.string ?? versionField.stringValue
        if !draft.isEmpty { return draft }
        let ver = info?.version ?? ""
        return (ver.hasPrefix("v") || ver.hasPrefix("V")) ? String(ver.dropFirst()) : ver
    }

    private func syncDraftFromInfo(force: Bool = false) {
        guard !isUpdatingVersion, force || versionField.currentEditor() == nil else { return }
        let ver = info?.version ?? ""
        let clean = (ver.hasPrefix("v") || ver.hasPrefix("V")) ? String(ver.dropFirst()) : ver
        if versionField.stringValue != clean { versionField.stringValue = clean }
        versionBaseline = clean
        isVersionDirty = false
    }

    private func handleInfoVersionChanged() {
        let ver = info?.version ?? ""
        let clean = (ver.hasPrefix("v") || ver.hasPrefix("V")) ? String(ver.dropFirst()) : ver
        if isUpdatingVersion {
            isUpdatingVersion = false
            if clean != versionField.stringValue {
                syncDraftFromInfo(force: true)
            }
        } else {
            syncDraftFromInfo()
        }
    }

    private func applyVersion(_ newVersion: String) {
        guard let info else { return }
        let cleanNew = (newVersion.hasPrefix("v") || newVersion.hasPrefix("V")) ? String(newVersion.dropFirst()) : newVersion
        isUpdatingVersion = true
        versionField.stringValue = cleanNew
        if SidebarProbe.updatePackageVersion(directory: rootPath, manifest: info.manifest, newVersion: cleanNew) {
            versionBaseline = cleanNew
            isVersionDirty = false
            onVersionUpdated()
        } else {
            isUpdatingVersion = false
            syncDraftFromInfo(force: true)
        }
        needsLayout = true
    }

    private func commitVersionChange() {
        guard isVersionDirty else {
            syncDraftFromInfo(force: true)
            return
        }
        let trimmed = versionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            syncDraftFromInfo(force: true)
            return
        }
        applyVersion(trimmed)
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === versionField, !isUpdatingVersion else { return }
        let value = versionField.currentEditor()?.string ?? versionField.stringValue
        isVersionDirty = value != versionBaseline
        needsLayout = true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard notification.object as? NSTextField === versionField else { return }
        refreshAppearance()
        if !isCancelling { commitVersionChange() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === versionField, !textView.hasMarkedText() else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitVersionChange()
            window?.makeFirstResponder(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            isCancelling = true
            defer { isCancelling = false }
            syncDraftFromInfo(force: true)
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let boxTracking { removeTrackingArea(boxTracking) }
        let area = NSTrackingArea(rect: versionBox.frame, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        boxTracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { hoverVersionBox = true; refreshAppearance() }
    override func mouseExited(with event: NSEvent) { hoverVersionBox = false; refreshAppearance() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshAppearance() }

    private func refreshAppearance() {
        let focused = versionField.currentEditor() != nil
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let boxAlpha: CGFloat = (hoverVersionBox || focused) ? 0.1 : 0.06
            versionBox.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(boxAlpha).cgColor
            versionBox.layer?.borderWidth = focused ? 1 : 0
            versionBox.layer?.borderColor = focused ? NSColor.labelColor.withAlphaComponent(0.25).cgColor : nil
            versionSegmented.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
            let sepColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
            sep1.layer?.backgroundColor = sepColor
            sep2.layer?.backgroundColor = sepColor
        }
    }

    override func layout() {
        super.layout()
        let left: CGFloat = 16
        let right = bounds.width - 8
        let row1Y: CGFloat = 3
        appIcon.frame = NSRect(x: left, y: row1Y + 3, width: 14, height: 14)
        fallbackIcon.frame = appIcon.frame

        var row1Right = right
        if !repoButton.isHidden {
            row1Right -= 20
            repoButton.frame = NSRect(x: row1Right, y: row1Y, width: 20, height: 20)
        }
        let nameX = left + 18
        let nameFont = nameLabel.font ?? NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.secondarySize, weight: .regular)
        let nameCellSize = nameLabel.cell?.cellSize ?? NSSize(
            width: ceil((nameLabel.stringValue as NSString).size(withAttributes: [.font: nameFont]).width),
            height: 17
        )
        let measuredNameWidth = ceil(nameCellSize.width) + 4
        let nameHeight = ceil(nameCellSize.height)
        let nameWidth = min(measuredNameWidth, max(0, row1Right - nameX - (copyNameButton.isHidden ? 0 : 22)))
        nameLabel.frame = NSRect(x: nameX, y: row1Y + floor((20 - nameHeight) / 2), width: nameWidth, height: nameHeight)
        if !copyNameButton.isHidden {
            copyNameButton.frame = NSRect(x: nameLabel.frame.maxX + 4, y: row1Y + 2, width: 16, height: 16)
        }

        if !versionBox.isHidden {
            let row2Y: CGFloat = 28
            let font = versionField.font ?? .monospacedSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
            let sample = (versionField.currentEditor()?.string ?? versionField.stringValue)
            let textToMeasure = sample.isEmpty ? "0.0.0" : sample
            let measured = ceil((textToMeasure as NSString).size(withAttributes: [.font: font]).width)
            let boxWidth = min(max(44, measured + 20), max(60, right - left - 68))
            versionBox.frame = NSRect(x: left, y: row2Y, width: boxWidth, height: 20)
            let vHeight = ceil((vPrefix.cell?.cellSize ?? vPrefix.intrinsicContentSize).height)
            let fieldHeight = max(vHeight, ceil((versionField.cell?.cellSize ?? versionField.intrinsicContentSize).height))
            vPrefix.frame = NSRect(x: 5, y: floor((20 - vHeight) / 2), width: 9, height: vHeight)
            versionField.frame = NSRect(x: 15, y: floor((20 - fieldHeight) / 2), width: max(16, boxWidth - 20), height: fieldHeight)

            versionSegmented.frame = NSRect(x: versionBox.frame.maxX + 6, y: row2Y + 1, width: 58, height: 18)
            plusButton.frame = NSRect(x: 1, y: 1, width: 18, height: 16)
            sep1.frame = NSRect(x: 19, y: 4, width: 1, height: 10)
            minusButton.frame = NSRect(x: 20, y: 1, width: 18, height: 16)
            sep2.frame = NSRect(x: 38, y: 4, width: 1, height: 10)
            menuButton.frame = NSRect(x: 39, y: 1, width: 18, height: 16)
        }
    }
}
