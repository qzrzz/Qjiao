import AppKit
import UniformTypeIdentifiers

// MARK: - Favicon Loader (Pure AppKit / Foundation)

/// 网页 Favicon 缓存与异步加载器，供 Launcher Web 项使用。
@MainActor
enum FaviconLoader {
    private static let memoryCache = NSCache<NSURL, NSImage>()
    private static var inFlight: [URL: [(NSImage?) -> Void]] = [:]

    static func cachedImage(for url: URL) -> NSImage? {
        memoryCache.object(forKey: url as NSURL)
    }

    static func load(url: URL, completion: @escaping (NSImage?) -> Void) {
        if let cached = memoryCache.object(forKey: url as NSURL) {
            completion(cached)
            return
        }
        if inFlight[url] != nil {
            inFlight[url]?.append(completion)
            return
        }
        inFlight[url] = [completion]
        Task {
            let data: Data?
            if let disk = loadFromDisk(url: url) {
                data = disk
            } else {
                data = await fetchFaviconData(for: url)
                if let data { saveToDisk(data, url: url) }
            }
            let image = data.flatMap(NSImage.init(data:))
            if let image { memoryCache.setObject(image, forKey: url as NSURL) }
            let callbacks = inFlight.removeValue(forKey: url) ?? []
            for callback in callbacks { callback(image) }
        }
    }

    private static func fetchFaviconData(for pageURL: URL) async -> Data? {
        if let defaultFavURL = defaultFaviconURL(for: pageURL),
           let (data, response) = try? await URLSession.shared.data(from: defaultFavURL),
           let httpResponse = response as? HTTPURLResponse,
           (200...299).contains(httpResponse.statusCode),
           NSImage(data: data) != nil {
            return data
        }
        guard let (htmlData, htmlResponse) = try? await URLSession.shared.data(from: pageURL),
              let httpResponse = htmlResponse as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode),
              let htmlString = String(data: htmlData, encoding: .utf8) ?? String(data: htmlData, encoding: .ascii) else {
            return nil
        }
        let prefixText = String(htmlString.prefix(300))
        guard let href = extractFaviconHref(from: prefixText) ?? extractFaviconHref(from: htmlString),
              let resolvedURL = resolveFaviconURL(href: href, baseURL: pageURL) else {
            return nil
        }
        guard let (iconData, iconResponse) = try? await URLSession.shared.data(from: resolvedURL),
              let iconHttpResponse = iconResponse as? HTTPURLResponse,
              (200...299).contains(iconHttpResponse.statusCode),
              NSImage(data: iconData) != nil else {
            return nil
        }
        return iconData
    }

    static func extractFaviconHref(from html: String) -> String? {
        let linkPattern = #"<link[^>]+(?:rel=["']?(?:shortcut icon|icon)["']?)[^>]*>"#
        guard let linkRegex = try? NSRegularExpression(pattern: linkPattern, options: [.caseInsensitive]),
              let match = linkRegex.firstMatch(in: html, options: [], range: NSRange(location: 0, length: html.utf16.count)),
              let range = Range(match.range, in: html) else { return nil }
        let linkTag = String(html[range])
        let hrefPattern = #"href=["']?([^"'\s>]+)["']?"#
        guard let hrefRegex = try? NSRegularExpression(pattern: hrefPattern, options: [.caseInsensitive]),
              let hrefMatch = hrefRegex.firstMatch(in: linkTag, options: [], range: NSRange(location: 0, length: linkTag.utf16.count)),
              let hrefRange = Range(hrefMatch.range(at: 1), in: linkTag) else { return nil }
        return String(linkTag[hrefRange])
    }

    static func resolveFaviconURL(href: String, baseURL: URL) -> URL? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") { return URL(string: trimmed) }
        if trimmed.hasPrefix("//") { return URL(string: "\(baseURL.scheme ?? "https"):\(trimmed)") }
        if trimmed.hasPrefix("/") {
            guard let scheme = baseURL.scheme, let host = baseURL.host else { return nil }
            let portString = baseURL.port.map { ":\($0)" } ?? ""
            return URL(string: "\(scheme)://\(host)\(portString)\(trimmed)")
        }
        return URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
    }

    private static func defaultFaviconURL(for pageURL: URL) -> URL? {
        guard let host = pageURL.host else { return nil }
        var components = URLComponents()
        components.scheme = pageURL.scheme ?? "https"
        components.host = host
        components.path = "/favicon.ico"
        return components.url
    }

    private static func loadFromDisk(url: URL) -> Data? { try? Data(contentsOf: fileURL(for: url)) }

    private static func saveToDisk(_ data: Data, url: URL) {
        let directory = AppSettings.configURL.deletingLastPathComponent().appendingPathComponent("favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(for: url), options: .atomic)
    }

    private static func fileURL(for url: URL) -> URL {
        let key = url.absoluteString.utf8.reduce(UInt64(14_695_981_039_346_656_037)) {
            ($0 ^ UInt64($1)) &* 1_099_511_628_211
        }
        let directory = AppSettings.configURL.deletingLastPathComponent().appendingPathComponent("favicons", isDirectory: true)
        return directory.appendingPathComponent(String(key, radix: 16) + ".ico")
    }
}

// MARK: - Native Launcher Row + Inline Editor

/// 单个 Launcher 行与可展开的内联编辑器；支持拖拽手柄重排，编辑时保留输入焦点。
final class NativeLauncherRowView: NSView, NSTextFieldDelegate {
    private let card = NSView()
    private let headerRow = NSView()
    private let dragHandle = LauncherDragHandleView()
    private let cliIcon = NativeTerminalAppIconView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let runButton = NativeSidebarButton()
    private let toggleButton = NativeSidebarButton()

    private let editorContainer = NSView()
    private let typeLabel = NSTextField(labelWithString: "")
    private let typePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let titleField = NSTextField()

    private let primaryField = NSTextField()
    private let chooseButton = NSButton(title: "", target: nil, action: nil)
    private let templateCaption = NSTextField(labelWithString: "")
    private let templateVSCode = NSButton(title: "", target: nil, action: nil)
    private let templateWebStorm = NSButton(title: "", target: nil, action: nil)

    private let secondaryField = NSTextField()
    private let cliLabel = NSTextField(labelWithString: "")
    private let cliPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let splitLabel = NSTextField(labelWithString: "")
    private let splitPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let helpLabel = NSTextField(wrappingLabelWithString: "")
    private let deleteButton = NSButton(title: "", target: nil, action: nil)

    private var command = ProjectLaunchCommand()
    private var projectDirectory = ""
    private var isExpanded = false
    private var isDragged = false
    private var hoveringRow = false
    private var requestedFaviconURL: URL?
    private var tracking: NSTrackingArea?

    var onRun: (ProjectLaunchCommand) -> Void = { _ in }
    var onToggleExpanded: (UUID) -> Void = { _ in }
    var onUpdate: (ProjectLaunchCommand) -> Void = { _ in }
    var onDelete: (UUID) -> Void = { _ in }
    var onDragMove: (UUID, NSPoint) -> Void = { _, _ in }
    var onDragEnd: () -> Void = {}

    override var isFlipped: Bool { true }

    static func rowHeight(for command: ProjectLaunchCommand, expanded: Bool) -> CGFloat {
        let headerH = max(26, SidebarTypography.rowMinHeight + 4)
        guard expanded else { return headerH }
        let editorH: CGFloat
        switch command.type {
        case .terminal: editorH = 178
        case .application: editorH = 210
        case .finderFolder: editorH = 148
        case .web: editorH = 136
        case .agentCLI: editorH = 214
        }
        return headerH + editorH
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        card.wantsLayer = true
        card.layer?.cornerRadius = 8

        iconView.imageScaling = .scaleProportionallyDown
        titleLabel.usesSingleLineMode = true
        titleLabel.lineBreakMode = .byTruncatingTail

        dragHandle.onDrag = { [weak self] windowPoint in
            guard let self else { return }
            onDragMove(command.id, windowPoint)
        }
        dragHandle.onEnd = { [weak self] in
            self?.onDragEnd()
        }
        runButton.onInvoke = { [weak self] in
            guard let self else { return }
            onRun(command)
        }
        toggleButton.onInvoke = { [weak self] in
            guard let self else { return }
            onToggleExpanded(command.id)
        }

        [dragHandle, cliIcon, iconView, titleLabel, runButton, toggleButton].forEach(headerRow.addSubview)

        for field in [titleField, primaryField, secondaryField] {
            field.isEditable = true
            field.isSelectable = true
            field.bezelStyle = .roundedBezel
            field.controlSize = .small
            field.delegate = self
        }
        primaryField.usesSingleLineMode = false
        secondaryField.usesSingleLineMode = false

        typePopup.controlSize = .small
        typePopup.target = self
        typePopup.action = #selector(typeChanged)

        splitPopup.controlSize = .small
        splitPopup.target = self
        splitPopup.action = #selector(splitChanged)

        cliPopup.controlSize = .small
        cliPopup.target = self
        cliPopup.action = #selector(cliSelected)

        chooseButton.controlSize = .small
        chooseButton.bezelStyle = .push
        chooseButton.target = self
        chooseButton.action = #selector(chooseClicked)

        for (btn, path) in [(templateVSCode, "/Applications/Visual Studio Code.app"), (templateWebStorm, "/Applications/WebStorm.app")] {
            btn.controlSize = .mini
            btn.bezelStyle = .push
            btn.target = self
            btn.action = #selector(templateClicked(_:))
            btn.identifier = NSUserInterfaceItemIdentifier(path)
        }

        deleteButton.controlSize = .small
        deleteButton.bezelStyle = .push
        deleteButton.hasDestructiveAction = true
        deleteButton.target = self
        deleteButton.action = #selector(deleteClicked)

        for label in [typeLabel, templateCaption, cliLabel, splitLabel, helpLabel] {
            label.textColor = .secondaryLabelColor
        }

        [typeLabel, typePopup, titleField, primaryField, chooseButton,
         templateCaption, templateVSCode, templateWebStorm,
         secondaryField, cliLabel, cliPopup, splitLabel, splitPopup, helpLabel, deleteButton]
            .forEach(editorContainer.addSubview)

        card.addSubview(headerRow)
        card.addSubview(editorContainer)
        addSubview(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        command: ProjectLaunchCommand,
        projectDirectory: String,
        expanded: Bool,
        dragged: Bool
    ) {
        let idChanged = self.command.id != command.id
        self.command = command
        self.projectDirectory = projectDirectory
        self.isExpanded = expanded
        self.isDragged = dragged

        if idChanged {
            for field in [titleField, primaryField, secondaryField] where field.currentEditor() != nil {
                field.abortEditing()
            }
        }

        alphaValue = dragged ? 0.4 : 1.0
        titleLabel.stringValue = command.displayTitle
        titleLabel.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.secondarySize, weight: .regular)
        titleLabel.textColor = Theme.secondaryForeground
        titleLabel.toolTip = commandTooltip(command)

        runButton.configure("play.fill", label: L10n.format("Run %@", command.displayTitle), active: true)
        toggleButton.configure(expanded ? "chevron.up" : "chevron.down", label: L10n.t(expanded ? "Hide Options" : "Show Options"))

        configureHeaderIcon(command)

        editorContainer.isHidden = !expanded
        if expanded {
            configureEditor(command)
        }
        refreshAppearance()
        needsLayout = true
    }

    private func configureHeaderIcon(_ command: ProjectLaunchCommand) {
        cliIcon.isHidden = true
        iconView.isHidden = false
        requestedFaviconURL = nil
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        switch command.type {
        case .terminal:
            if let source = cliSource(for: command.content) {
                iconView.isHidden = true
                cliIcon.isHidden = false
                cliIcon.configure(source: source, size: 14, isSelected: true, isDark: dark)
            } else {
                iconView.image = NSImage(systemSymbolName: command.type.systemImage, accessibilityDescription: nil)
                iconView.contentTintColor = Theme.cursor
            }
        case .application:
            if !command.target.isEmpty {
                iconView.image = NSWorkspace.shared.icon(forFile: command.target)
                iconView.contentTintColor = nil
            } else {
                iconView.image = NSImage(systemSymbolName: command.type.systemImage, accessibilityDescription: nil)
                iconView.contentTintColor = .secondaryLabelColor
            }
        case .finderFolder:
            iconView.image = NSImage(systemSymbolName: command.type.systemImage, accessibilityDescription: nil)
            iconView.contentTintColor = .systemBlue
        case .web:
            if let url = webpageURL(for: command.content) {
                requestedFaviconURL = url
                if let cached = FaviconLoader.cachedImage(for: url) {
                    iconView.image = cached
                    iconView.contentTintColor = nil
                } else {
                    iconView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
                    iconView.contentTintColor = .secondaryLabelColor
                    FaviconLoader.load(url: url) { [weak self] loaded in
                        guard let self, requestedFaviconURL == url, let loaded else { return }
                        iconView.image = loaded
                        iconView.contentTintColor = nil
                    }
                }
            } else {
                iconView.image = NSImage(systemSymbolName: command.type.systemImage, accessibilityDescription: nil)
                iconView.contentTintColor = .secondaryLabelColor
            }
        case .agentCLI:
            let cli = command.target.trimmingCharacters(in: .whitespacesAndNewlines)
            let cliName = cli.isEmpty ? (AIToolRegistry.shared.preferredTool?.cliCommand ?? "agy") : cli
            if let source = TerminalAppIconCatalog.shared.source(forProcessName: cliName) {
                iconView.isHidden = true
                cliIcon.isHidden = false
                cliIcon.configure(source: source, size: 14, isSelected: true, isDark: dark)
            } else if let tool = AIToolRegistry.shared.installedTools.first(where: { $0.cliCommand == cliName }),
                      let icon = tool.iconImage(size: 14) {
                iconView.image = icon
                iconView.contentTintColor = nil
            } else {
                iconView.image = NSImage(systemSymbolName: command.type.systemImage, accessibilityDescription: nil)
                iconView.contentTintColor = Theme.cursor
            }
        }
    }

    private func configureEditor(_ command: ProjectLaunchCommand) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.secondarySize, weight: .regular)
        let smallFont = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
        for label in [typeLabel, templateCaption, cliLabel, splitLabel, helpLabel] {
            label.font = smallFont
        }
        for field in [titleField, primaryField, secondaryField] {
            field.font = font
        }

        typeLabel.stringValue = L10n.t("Type")
        typePopup.removeAllItems()
        for type in ProjectLaunchCommandType.allCases {
            let item = NSMenuItem(title: type.title, action: nil, keyEquivalent: "")
            item.representedObject = type.rawValue
            item.image = NSImage(systemSymbolName: type.systemImage, accessibilityDescription: nil)
            typePopup.menu?.addItem(item)
            if type == command.type { typePopup.select(item) }
        }

        titleField.placeholderString = L10n.t(
            command.type == .terminal || command.type == .agentCLI ? "Optional tab title" : "Optional name"
        )
        set(titleField, to: command.title)

        splitLabel.stringValue = L10n.t("Split")
        splitPopup.removeAllItems()
        for split in ProjectLaunchSplit.allCases {
            let item = NSMenuItem(title: split.title, action: nil, keyEquivalent: "")
            item.representedObject = split.rawValue
            splitPopup.menu?.addItem(item)
            if split == command.split { splitPopup.select(item) }
        }

        chooseButton.title = L10n.t("Choose…")
        templateCaption.stringValue = L10n.t("Templates")
        templateVSCode.title = L10n.t("VS Code")
        templateWebStorm.title = L10n.t("WebStorm")
        deleteButton.title = L10n.t("Delete")

        let showChoose = command.type == .application || command.type == .finderFolder
        let showTemplates = command.type == .application
        let showSecondary = command.type == .application
        let showCLI = command.type == .agentCLI
        let showSplit = command.type == .terminal || command.type == .agentCLI

        chooseButton.isHidden = !showChoose
        templateCaption.isHidden = !showTemplates
        templateVSCode.isHidden = !showTemplates
        templateWebStorm.isHidden = !showTemplates
        secondaryField.isHidden = !showSecondary
        cliLabel.isHidden = !showCLI
        cliPopup.isHidden = !showCLI
        splitLabel.isHidden = !showSplit
        splitPopup.isHidden = !showSplit

        switch command.type {
        case .terminal:
            primaryField.placeholderString = L10n.t("Command")
            set(primaryField, to: command.content)
            helpLabel.stringValue = L10n.t("Runs in a new terminal at the project directory.")
        case .application:
            primaryField.placeholderString = L10n.t("Application")
            set(primaryField, to: command.target)
            secondaryField.placeholderString = L10n.t("Arguments")
            set(secondaryField, to: command.content)
            helpLabel.stringValue = L10n.t("Argument text is passed to the application as one argument.")
        case .finderFolder:
            primaryField.placeholderString = "./"
            set(primaryField, to: command.content)
            helpLabel.stringValue = L10n.t("Opens this folder in Finder.")
        case .web:
            primaryField.placeholderString = L10n.t("URL")
            set(primaryField, to: command.content)
            helpLabel.stringValue = L10n.t("A scheme is optional; https:// is used when omitted.")
        case .agentCLI:
            cliLabel.stringValue = L10n.t("AI CLI")
            populateCLIPopup(selected: command.target)
            secondaryField.isHidden = false
            secondaryField.placeholderString = L10n.t("e.g. agy")
            set(secondaryField, to: command.target)
            primaryField.placeholderString = L10n.t("Prompt")
            set(primaryField, to: command.content)
            helpLabel.stringValue = L10n.t("Opens terminal and runs the AI CLI with the preset prompt.")
        }
    }

    private func populateCLIPopup(selected rawTarget: String) {
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = trimmed.isEmpty ? (AIToolRegistry.shared.preferredTool?.cliCommand ?? "agy") : trimmed
        cliPopup.removeAllItems()
        let cliTools = AIToolRegistry.shared.installedTools.filter { $0.kind == .cli }
        if cliTools.isEmpty {
            for cmd in ["agy", "claude", "codex", "opencode", "ollama"] {
                let item = NSMenuItem(title: cmd, action: nil, keyEquivalent: "")
                item.representedObject = cmd
                cliPopup.menu?.addItem(item)
                if cmd == current { cliPopup.select(item) }
            }
        } else {
            for tool in cliTools {
                let cmd = tool.cliCommand ?? tool.displayName
                let item = NSMenuItem(title: tool.displayName, action: nil, keyEquivalent: "")
                item.representedObject = cmd
                cliPopup.menu?.addItem(item)
                if cmd == current { cliPopup.select(item) }
            }
        }
    }

    private func set(_ field: NSTextField, to value: String) {
        guard field.currentEditor() == nil, field.stringValue != value else { return }
        field.stringValue = value
    }

    // MARK: - Actions & Editing

    @objc private func typeChanged() {
        guard let raw = typePopup.selectedItem?.representedObject as? String,
              let next = ProjectLaunchCommandType(rawValue: raw),
              next != command.type else { return }
        command.type = next
        onUpdate(command)
    }

    @objc private func splitChanged() {
        guard let raw = splitPopup.selectedItem?.representedObject as? String,
              let next = ProjectLaunchSplit(rawValue: raw),
              next != command.split else { return }
        command.split = next
        onUpdate(command)
    }

    @objc private func cliSelected() {
        guard let cmd = cliPopup.selectedItem?.representedObject as? String else { return }
        command.target = cmd
        set(secondaryField, to: cmd)
        onUpdate(command)
    }

    @objc private func chooseClicked() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        if command.type == .application {
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowedContentTypes = [.applicationBundle]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            command.target = url.path
            primaryField.stringValue = url.path
        } else {
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            if !projectDirectory.isEmpty {
                panel.directoryURL = ProjectLaunchCommand.resolveFolderURL(command.content, projectDirectory: projectDirectory)
            }
            guard panel.runModal() == .OK, let url = panel.url else { return }
            command.content = url.path
            primaryField.stringValue = url.path
        }
        onUpdate(command)
    }

    @objc private func templateClicked(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        command.target = path
        primaryField.stringValue = path
        onUpdate(command)
    }

    @objc private func deleteClicked() {
        onDelete(command.id)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        let value = field.currentEditor()?.string ?? field.stringValue
        if field === titleField {
            command.title = value
        } else if field === primaryField {
            if command.type == .application { command.target = value }
            else { command.content = value }
        } else if field === secondaryField {
            if command.type == .application { command.content = value }
            else if command.type == .agentCLI { command.target = value }
        }
        onUpdate(command)
    }

    // MARK: - Appearance & Layout

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { hoveringRow = true; refreshAppearance() }
    override func mouseExited(with event: NSEvent) { hoveringRow = false; refreshAppearance() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshAppearance() }

    private func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isExpanded {
                card.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
            } else if hoveringRow && !isDragged {
                card.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
            } else {
                card.layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }

    override func layout() {
        super.layout()
        card.frame = NSRect(x: 12, y: 0, width: max(0, bounds.width - 16), height: bounds.height)
        let cw = card.bounds.width
        let headerH = max(26, SidebarTypography.rowMinHeight + 4)
        headerRow.frame = NSRect(x: 0, y: 0, width: cw, height: headerH)
        let cy = floor((headerH - 18) / 2)
        dragHandle.frame = NSRect(x: 6, y: cy + 2, width: 14, height: 14)
        iconView.frame = NSRect(x: 25, y: cy + 2, width: 14, height: 14)
        cliIcon.frame = iconView.frame
        toggleButton.frame = NSRect(x: max(0, cw - 24), y: cy, width: 18, height: 18)
        runButton.frame = NSRect(x: max(0, toggleButton.frame.minX - 20), y: cy, width: 18, height: 18)
        titleLabel.frame = NSRect(x: 44, y: floor((headerH - 17) / 2), width: max(0, runButton.frame.minX - 48), height: 17)

        guard !editorContainer.isHidden else { return }
        editorContainer.frame = NSRect(x: 0, y: headerH, width: cw, height: max(0, card.bounds.height - headerH))
        let x: CGFloat = 12
        let w = max(0, cw - 24)
        var y: CGFloat = 4

        let labelW: CGFloat = 52
        typeLabel.frame = NSRect(x: x, y: y + 3, width: labelW, height: 16)
        typePopup.frame = NSRect(x: x + labelW + 6, y: y, width: max(0, w - labelW - 6), height: 22)
        y += 29

        titleField.frame = NSRect(x: x, y: y, width: w, height: 22)
        y += 29

        switch command.type {
        case .terminal:
            primaryField.frame = NSRect(x: x, y: y, width: w, height: 42)
            y += 49
            splitLabel.frame = NSRect(x: x, y: y + 3, width: labelW, height: 16)
            splitPopup.frame = NSRect(x: x + labelW + 6, y: y, width: max(0, w - labelW - 6), height: 22)
            y += 29
        case .application:
            let chooseW: CGFloat = 68
            primaryField.frame = NSRect(x: x, y: y, width: max(0, w - chooseW - 6), height: 22)
            chooseButton.frame = NSRect(x: primaryField.frame.maxX + 6, y: y, width: chooseW, height: 22)
            y += 28
            let capW = min(64, templateCaption.intrinsicContentSize.width + 4)
            templateCaption.frame = NSRect(x: x, y: y + 2, width: capW, height: 16)
            let vsW = max(56, templateVSCode.intrinsicContentSize.width + 10)
            let wsW = max(62, templateWebStorm.intrinsicContentSize.width + 10)
            templateVSCode.frame = NSRect(x: x + capW + 4, y: y, width: vsW, height: 18)
            templateWebStorm.frame = NSRect(x: templateVSCode.frame.maxX + 5, y: y, width: wsW, height: 18)
            y += 25
            secondaryField.frame = NSRect(x: x, y: y, width: w, height: 22)
            y += 29
        case .finderFolder:
            let chooseW: CGFloat = 68
            primaryField.frame = NSRect(x: x, y: y, width: max(0, w - chooseW - 6), height: 22)
            chooseButton.frame = NSRect(x: primaryField.frame.maxX + 6, y: y, width: chooseW, height: 22)
            y += 29
        case .web:
            primaryField.frame = NSRect(x: x, y: y, width: w, height: 22)
            y += 29
        case .agentCLI:
            let cliLabelW = min(44, cliLabel.intrinsicContentSize.width + 4)
            cliLabel.frame = NSRect(x: x, y: y + 3, width: cliLabelW, height: 16)
            let popupW = max(72, floor((w - cliLabelW - 10) * 0.45))
            cliPopup.frame = NSRect(x: x + cliLabelW + 4, y: y, width: popupW, height: 22)
            secondaryField.frame = NSRect(x: cliPopup.frame.maxX + 6, y: y, width: max(0, x + w - cliPopup.frame.maxX - 6), height: 22)
            y += 29
            primaryField.frame = NSRect(x: x, y: y, width: w, height: 42)
            y += 49
            splitLabel.frame = NSRect(x: x, y: y + 3, width: labelW, height: 16)
            splitPopup.frame = NSRect(x: x + labelW + 6, y: y, width: max(0, w - labelW - 6), height: 22)
            y += 29
        }

        helpLabel.frame = NSRect(x: x, y: y, width: w, height: 28)
        y += 30
        let delW = max(62, deleteButton.intrinsicContentSize.width + 12)
        deleteButton.frame = NSRect(x: max(x, x + w - delW), y: y, width: delW, height: 20)
    }

    private func cliSource(for commandText: String) -> TerminalAppIconSource? {
        let trimmed = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        var candidates: [String] = []
        for token in tokens {
            if token.contains("=") && !token.contains("/") { continue }
            if token.hasPrefix("-") { continue }
            candidates.append(token)
            if candidates.count >= 3 { break }
        }
        return TerminalAppIconCatalog.shared.source(forProcessNames: candidates)
    }

    private func webpageURL(for text: String) -> URL? {
        let rawURL = text.contains("://") ? text : "https://\(text)"
        guard let url = URL(string: rawURL), let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private func commandTooltip(_ command: ProjectLaunchCommand) -> String {
        switch command.type {
        case .application:
            let arguments = command.content.isEmpty ? "No arguments" : command.content
            return "\(command.target)\n\(arguments)"
        case .agentCLI:
            let cli = command.target.isEmpty ? (AIToolRegistry.shared.preferredTool?.cliCommand ?? "agy") : command.target
            let prompt = command.content.isEmpty ? "No prompt" : command.content
            return "\(cli)\n\(prompt)"
        default:
            return command.content
        }
    }
}

private final class LauncherDragHandleView: NSImageView {
    var onDrag: (NSPoint) -> Void = { _ in }
    var onEnd: () -> Void = {}
    private var dragging = false
    private var hovered = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        contentTintColor = .tertiaryLabelColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; contentTintColor = .labelColor }
    override func mouseExited(with event: NSEvent) { hovered = false; contentTintColor = .tertiaryLabelColor }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        NSCursor.closedHand.set()
    }
    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        onDrag(event.locationInWindow)
    }
    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        NSCursor.arrow.set()
        onEnd()
    }
}
