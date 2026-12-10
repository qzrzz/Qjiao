import AppKit

/// 主窗格的空白状态接收 Finder 文件，并保留空白处的原生窗口拖动。
final class NativeWorkspaceEmptyView: NSView {
    private let dragArea = WindowDragNSView()
    private let illustration = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let glass = NSGlassEffectView()
    private let button = NativeIconTitleButton()
    private let dropBorder = CAShapeLayer()
    private var hasProject = false
    private var targeted = false
    var onCreate: (Bool) -> Void = { _ in }
    var onOpenDirectory: (URL) -> Void = { _ in }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(dropBorder)
        dropBorder.fillColor = nil
        dropBorder.lineWidth = 2
        dropBorder.lineDashPattern = [6, 4]
        dropBorder.isHidden = true
        registerForDraggedTypes([.fileURL])

        illustration.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        illustration.imageScaling = .scaleProportionallyUpOrDown
        title.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        title.alignment = .center
        detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detail.alignment = .center
        detail.maximumNumberOfLines = 2
        glass.cornerRadius = 12
        if #available(macOS 27, *) { glass.effectIsInteractive = true }
        glass.contentView = button
        button.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .semibold)
        button.usesCustomForegroundTint = true
        button.contentTintColor = .white
        button.onInvoke = { [weak self] in
            guard let self else { return }
            onCreate(hasProject)
        }
        [dragArea, illustration, title, detail, glass].forEach { addSubview($0) }
        configure(hasProject: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(hasProject: Bool) {
        self.hasProject = hasProject
        let key = targeted ? "Drop folder here to open project" : (hasProject ? "No open sessions" : "No open projects")
        title.stringValue = L10n.t(key)
        detail.stringValue = L10n.t("Drag a folder here or click below to start")
        let action = L10n.t(hasProject ? "New Session" : "New Project")
        button.configure(hasProject ? "plus.square" : "folder.badge.plus", label: action,
                         text: "\(action)  \(hasProject ? "⌘T" : "⌘N")")
        effectiveAppearance.performAsCurrentDrawingAppearance {
            title.textColor = Theme.foreground
            detail.textColor = Theme.secondaryForeground.withAlphaComponent(0.75)
            button.contentTintColor = .white
            glass.tintColor = Theme.cursor
            dropBorder.strokeColor = Theme.cursor.cgColor
        }
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            title.textColor = Theme.foreground
            detail.textColor = Theme.secondaryForeground.withAlphaComponent(0.75)
            button.contentTintColor = .white
            glass.tintColor = Theme.cursor
            dropBorder.strokeColor = Theme.cursor.cgColor
        }
    }

    override func layout() {
        super.layout()
        dragArea.frame = bounds
        let width = max(0, min(bounds.width - 20, 390))
        let art = max(0, min(128, bounds.height - 114))
        let groupHeight = art + 103
        let y = max(0, (bounds.height - groupHeight) / 2)
        illustration.frame = NSRect(x: bounds.midX - art / 2, y: y, width: art, height: art)
        title.frame = NSRect(x: bounds.midX - width / 2, y: y + art + 14, width: width, height: 18)
        detail.frame = NSRect(x: bounds.midX - width / 2, y: y + art + 36, width: width, height: 24)
        let buttonWidth = min(width, max(152, button.preferredWidth + 22))
        glass.frame = NSRect(x: bounds.midX - buttonWidth / 2, y: y + art + 67, width: buttonWidth, height: 38)
        let outlineWidth = min(bounds.width - 4, width + 24)
        let outline = NSRect(x: bounds.midX - outlineWidth / 2, y: max(2, y - 16),
                             width: max(0, outlineWidth), height: max(0, min(bounds.height - 4, groupHeight + 32)))
        dropBorder.frame = bounds
        dropBorder.path = CGPath(roundedRect: outline, cornerWidth: 20, cornerHeight: 20, transform: nil)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let pasteboard = sender.draggingPasteboard
        let accepted = !isInternalDrag(pasteboard) && !fileURLs(on: pasteboard).isEmpty
        setTargeted(accepted)
        return accepted ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { setTargeted(false) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        setTargeted(false)
        let pasteboard = sender.draggingPasteboard
        guard !isInternalDrag(pasteboard) else { return false }
        var directories = Set<URL>()
        for url in fileURLs(on: pasteboard) {
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else { continue }
            let target = (directory.boolValue ? url : url.deletingLastPathComponent()).standardizedFileURL
            if directories.insert(target).inserted { onOpenDirectory(target) }
        }
        return !directories.isEmpty
    }

    private func setTargeted(_ value: Bool) {
        guard targeted != value else { return }
        targeted = value
        dropBorder.isHidden = !value
        configure(hasProject: hasProject)
    }

    private func isInternalDrag(_ pasteboard: NSPasteboard) -> Bool {
        FileTreeModel.isDraggingFromTree
            || FileTreeModel.activeTreeDragPasteboardChangeCount == pasteboard.changeCount
            || pasteboard.availableType(from: [NSPasteboard.PasteboardType("com.qjiao.filetree-item")]) != nil
    }

    private func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}
