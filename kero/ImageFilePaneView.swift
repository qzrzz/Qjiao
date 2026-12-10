import AppKit
import Combine

/// 图像查看器缩放模式预设选项 (英文标题)
enum ImageZoomOption: Hashable, Identifiable, CaseIterable {
    case fit
    case p10
    case p25
    case p50
    case p100
    case p200
    case p400
    case p800

    var id: Self { self }

    /// 下拉菜单英文文案
    var title: String {
        switch self {
        case .fit: return L10n.t("Fit")
        case .p10: return "10%"
        case .p25: return "25%"
        case .p50: return "50%"
        case .p100: return "100%"
        case .p200: return "200%"
        case .p400: return "400%"
        case .p800: return "800%"
        }
    }

    /// 缩放倍率数值 (nil 表示由视口容器自适应，且不超过 100%)
    var ratio: CGFloat? {
        switch self {
        case .fit: return nil
        case .p10: return 0.10
        case .p25: return 0.25
        case .p50: return 0.50
        case .p100: return 1.00
        case .p200: return 2.00
        case .p400: return 4.00
        case .p800: return 8.00
        }
    }
}

typealias ImageBuildSheetFactory = @MainActor (String, NSImage) -> NSWindow

/// 图片窗格直接管理 AppKit 视口。移动鼠标只更新标尺指示与参考线。
final class ImageFilePaneView: NSView, PaneContentSurface {
    var surfaceView: NSView { self }
    override var isFlipped: Bool { true }

    private let file: FileTab
    private let preferences: UserDefaults
    private let makeImageBuildSheet: ImageBuildSheetFactory?
    private(set) var image: NSImage
    private var path: String
    private var actions = PaneContentActions()
    private var active = false
    private var subscriptions = Set<AnyCancellable>()
    private weak var buildSheet: NSWindow?

    private let toolbar = NativeImageToolbar()
    private let separator = NSBox()
    private let viewport = NSView()
    private let canvas = NativeImageCanvas()
    private let comparison = NativeImageComparisonView()
    private let guides = NativeImageGuides()
    private let horizontalRuler = NativeImageRuler(axis: .horizontal)
    private let verticalRuler = NativeImageRuler(axis: .vertical)
    private let rulerCorner = NSButton()
    private var hoverArea: NSTrackingArea?
    private var pointer: NSPoint?
    private let rulerSize: CGFloat = 20
    private let toolbarHeight: CGFloat = 32
    private static let backgroundKey = "imageViewerBackgroundMode"

    private var zoomOption: ImageZoomOption = .fit
    private var viewportTransform = ImageViewportTransform()
    private var currentScale: CGFloat = 1
    private var customZoomScale: CGFloat? {
        get { viewportTransform.customZoom }
        set { viewportTransform.customZoom = newValue }
    }
    private var offset: CGSize {
        get { viewportTransform.offset }
        set { viewportTransform.offset = newValue }
    }

    private var backgroundMode: ImageBackgroundMode
    private var rotationDegrees: Double = 0
    private var isFlippedHorizontal = false
    private var isFlippedVertical = false
    private var isCompareMode = false
    private var comparisonAsset: ImageComparisonAsset?
    private let comparisonDrop = ImageComparisonDropReceiver()
    private var splitRatio: CGFloat = 0.5
    private var isDropTargeted = false
    private var isRulerEnabled = false
    private var guideLines: [GuideLine] = []
    private var isGuidesLocked = false
    private var isGuidesVisible = true
    private var draft: ImageGuideDraft?
    private var guideGeometry = ImageGuideGeometry(origin: .zero, scale: 1, pixels: .zero, rulerInset: 0)
    private let metadataCache = ImageMetadataCache()
    private var metadata: ImageMetadata { metadataCache.value(for: image, path: file.path) }

    init(file: FileTab, image: NSImage, preferences: UserDefaults, makeImageBuildSheet: ImageBuildSheetFactory?) {
        self.file = file
        self.image = image
        self.path = file.path
        self.preferences = preferences
        self.makeImageBuildSheet = makeImageBuildSheet
        backgroundMode = Self.readBackgroundMode(preferences)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        viewport.clipsToBounds = true
        separator.boxType = .separator
        [toolbar, separator, viewport].forEach { addSubview($0) }
        [canvas, comparison, guides, horizontalRuler, verticalRuler, rulerCorner].forEach { viewport.addSubview($0) }
        rulerCorner.image = NSImage(systemSymbolName: "ruler", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .regular))
        rulerCorner.isBordered = false
        rulerCorner.imagePosition = .imageOnly
        rulerCorner.contentTintColor = .controlAccentColor
        rulerCorner.wantsLayer = true
        rulerCorner.target = self
        rulerCorner.action = #selector(toggleRulers)

        wireActions()
        L10n.shared.$language.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.refreshViewport() }
        }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: preferences).sink { [weak self] _ in
            Task { @MainActor in self?.refreshBackgroundMode() }
        }.store(in: &subscriptions)
        refreshAppearance()
        refreshViewport()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(image: NSImage) {
        guard self.image !== image || path != file.path else { return }
        self.image = image
        path = file.path
        refreshViewport()
    }

    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {
        self.actions = actions
        refreshAppearance()
    }

    func setVisible(_ visible: Bool) {
        guard active != visible else { return }
        active = visible
        if !visible {
            comparisonDrop.cancel()
            isDropTargeted = false
            publishPointer(nil)
            draft = nil
            if let buildSheet { buildSheet.sheetParent?.endSheet(buildSheet) }
        }
        refreshViewport()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshViewport()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        let appearance = effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Theme.background.withAlphaComponent(AppSettings.shared.terminalBackgroundOpacity).cgColor
            rulerCorner.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            rulerCorner.layer?.borderColor = NSColor.separatorColor.cgColor
            rulerCorner.layer?.borderWidth = 1
        }
    }

    override func layout() {
        super.layout()
        let top = min(toolbarHeight, bounds.height)
        toolbar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: top)
        separator.frame = NSRect(x: 0, y: top, width: bounds.width, height: 1)
        let newViewport = NSRect(x: 0, y: top + 1, width: bounds.width, height: max(0, bounds.height - top - 1))
        if viewport.frame != newViewport {
            viewport.frame = newViewport
            installHoverArea()
        }
        canvas.frame = viewport.bounds
        comparison.frame = viewport.bounds
        guides.frame = viewport.bounds
        // NSView's viewport is unflipped; the canvas and rulers use top-left coordinates.
        horizontalRuler.frame = NSRect(x: 0, y: max(0, viewport.bounds.height - rulerSize),
                                       width: viewport.bounds.width, height: rulerSize)
        verticalRuler.frame = NSRect(x: 0, y: 0, width: rulerSize, height: viewport.bounds.height)
        rulerCorner.frame = NSRect(x: 0, y: horizontalRuler.frame.minY, width: rulerSize, height: rulerSize)
        refreshViewport()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        installHoverArea()
    }

    private func installHoverArea() {
        if let hoverArea { removeTrackingArea(hoverArea) }
        hoverArea = nil
        guard active, isRulerEnabled || !guides.isHidden else { return }
        let area = NSTrackingArea(rect: viewport.frame,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .enabledDuringMouseDrag],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
        if let window, window.isKeyWindow { updatePointer(at: window.mouseLocationOutsideOfEventStream) }
    }

    override func mouseEntered(with event: NSEvent) { updatePointer(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { updatePointer(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { publishPointer(nil) }

    private func updatePointer(at location: NSPoint) {
        let point = canvas.convert(location, from: nil)
        publishPointer(canvas.bounds.contains(point) ? point : nil)
    }

    private func publishPointer(_ point: NSPoint?) {
        guard pointer != point else { return }
        pointer = point
        horizontalRuler.updatePointer(point?.x)
        verticalRuler.updatePointer(point?.y)
        if !guides.isHidden { guides.updatePointer(point) }
    }

    private static func readBackgroundMode(_ preferences: UserDefaults) -> ImageBackgroundMode {
        preferences.string(forKey: backgroundKey).flatMap(ImageBackgroundMode.init(rawValue:)) ?? .defaultTheme
    }

    private func refreshBackgroundMode() {
        let mode = Self.readBackgroundMode(preferences)
        guard mode != backgroundMode else { return }
        backgroundMode = mode
        refreshViewport()
    }

    private func setBackgroundMode(_ mode: ImageBackgroundMode) {
        preferences.set(mode.rawValue, forKey: Self.backgroundKey)
        refreshBackgroundMode()
    }

    private func wireActions() {
        let input: (ImageViewportInput) -> Void = { [weak self] in self?.applyViewportInput($0) }
        let menu: () -> NSMenu = { [weak self] in self?.makeImageContextMenu() ?? NSMenu() }
        canvas.onFocused = { [weak self] in self?.actions.onFocused() }
        canvas.onInput = input
        canvas.buildMenu = menu
        comparison.onInput = input
        comparison.buildViewportMenu = menu
        comparison.onAsset = { [weak self] in self?.setComparisonAsset($0) }
        comparison.onRemove = { [weak self] in
            self?.comparisonDrop.cancel()
            self?.setComparisonAsset(nil)
        }
        comparison.divider.onRatio = { [weak self] ratio in
            guard let self, splitRatio != ratio else { return }
            splitRatio = ratio
            refreshViewport(updateToolbar: false)
        }
        comparisonDrop.onAsset = { [weak self] in self?.setComparisonAsset($0) }
        comparisonDrop.onHighlight = { [weak self] highlighted in
            guard let self, isDropTargeted != highlighted else { return }
            isDropTargeted = highlighted
            refreshViewport(updateToolbar: false)
        }

        guides.onViewportInput = input
        guides.buildViewportMenu = menu
        guides.onChange = { [weak self] lines in
            self?.guideLines = lines
            self?.refreshGuides()
        }
        for ruler in [horizontalRuler, verticalRuler] {
            ruler.onViewportInput = input
            ruler.buildViewportMenu = menu
        }
        horizontalRuler.onDoubleClick = { [weak self] in self?.addGuide(at: $0.x, orientation: .vertical) }
        horizontalRuler.onGuideDrag = { [weak self] in self?.dragGuide(at: $0, orientation: .horizontal) }
        horizontalRuler.onGuideEnd = { [weak self] in self?.finishRulerDrag(at: $0.y, orientation: .horizontal) }
        verticalRuler.onDoubleClick = { [weak self] in self?.addGuide(at: $0.y, orientation: .horizontal) }
        verticalRuler.onGuideDrag = { [weak self] in self?.dragGuide(at: $0, orientation: .vertical) }
        verticalRuler.onGuideEnd = { [weak self] in self?.finishRulerDrag(at: $0.x, orientation: .vertical) }
        toolbar.onAction = { [weak self] in self?.perform($0) }
        toolbar.buildMenu = { [weak self] in self?.toolbarMenu(for: $0) }
    }

    private func applyViewportInput(_ input: ImageViewportInput) {
        let previous = viewportTransform
        viewportTransform.apply(input, presetZoom: currentScale, viewport: viewport.bounds.size)
        if viewportTransform != previous {
            let zoomChanged = viewportTransform.customZoom != previous.customZoom
            refreshViewport(updateToolbar: zoomChanged, updateComparison: zoomChanged)
        }
    }

    private func refreshViewport(updateToolbar: Bool = true, updateComparison: Bool = true) {
        let size = viewport.bounds.size
        let metadata = metadata
        let backing = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let baseSize = NSSize(width: CGFloat(metadata.pixelWidth) / backing, height: CGFloat(metadata.pixelHeight) / backing)
        let rotated = (Int(abs(rotationDegrees) / 90) % 2) != 0
        let rotatedSize = rotated ? NSSize(width: baseSize.height, height: baseSize.width) : baseSize
        let inset = isRulerEnabled ? rulerSize : 0
        currentScale = computeScale(containerSize: NSSize(width: max(10, size.width - inset), height: max(10, size.height - inset)),
                                    baseSize: rotatedSize)
        let imageSize = NSSize(width: baseSize.width * currentScale, height: baseSize.height * currentScale)
        let span = max(rotatedSize.width * currentScale, size.width)
        let splitOffset = span * (splitRatio - 0.5)
        canvas.update(.init(image: image, comparison: isCompareMode ? comparisonAsset?.image : nil,
                            imageSize: imageSize, offset: offset, rotation: rotationDegrees, horizontalFlip: isFlippedHorizontal,
                            verticalFlip: isFlippedVertical, zoom: currentScale, background: backgroundMode,
                            splitOffset: isCompareMode ? splitOffset : nil))

        if updateComparison {
            let receiver = active && isCompareMode ? comparisonDrop : nil
            canvas.dropReceiver = receiver
            comparison.dropReceiver = receiver
            comparison.isHidden = !isCompareMode
            if isCompareMode {
                comparison.update(before: .init(title: L10n.format("Original: %@", file.name), metadata: metadata),
                                  after: comparisonPhotoInfo, splitOffset: splitOffset, span: span,
                                  ratio: splitRatio, highlighted: isDropTargeted)
            }
        }
        let origin = NSPoint(x: (size.width - imageSize.width) / 2 + offset.width,
                             y: (size.height - imageSize.height) / 2 + offset.height)
        guideGeometry = ImageGuideGeometry(origin: origin, scale: imageSize.width / max(CGFloat(metadata.pixelWidth), 1),
                                           pixels: NSSize(width: metadata.pixelWidth, height: metadata.pixelHeight), rulerInset: inset)
        horizontalRuler.isHidden = !isRulerEnabled
        verticalRuler.isHidden = !isRulerEnabled
        rulerCorner.isHidden = !isRulerEnabled
        if isRulerEnabled {
            horizontalRuler.update(origin: origin.x, scale: guideGeometry.scale, pointer: pointer?.x)
            verticalRuler.update(origin: origin.y, scale: guideGeometry.scale, pointer: pointer?.y)
        }
        refreshGuides()
        if updateToolbar { refreshToolbar() }
    }

    private func refreshGuides() {
        let shownGuides = isGuidesVisible ? guideLines : []
        guides.isHidden = shownGuides.isEmpty && draft == nil
        guides.update(geometry: guideGeometry, guides: shownGuides, draft: draft,
                      locked: isGuidesLocked || !active, pointer: pointer)
        if active && (isRulerEnabled || !guides.isHidden) {
            if hoverArea == nil { installHoverArea() }
        } else if hoverArea != nil {
            installHoverArea()
            publishPointer(nil)
        }
    }

    private func addGuide(at point: CGFloat, orientation: GuideOrientation) {
        guard let snapped = guideGeometry.snap(screenPosition: point, orientation: orientation) else { return }
        guideLines.append(GuideLine(orientation: orientation, pixelPosition: snapped.position))
        refreshGuides()
    }

    private func dragGuide(at point: NSPoint, orientation: GuideOrientation) {
        let coordinate = orientation == .horizontal ? point.y : point.x
        guard let snapped = guideGeometry.snap(screenPosition: coordinate, orientation: orientation) else { return }
        draft = ImageGuideDraft(orientation: orientation, position: snapped.position)
        publishPointer(point)
        refreshGuides()
    }

    private func finishRulerDrag(at point: CGFloat, orientation: GuideOrientation) {
        if point > rulerSize, let draft {
            guideLines.append(GuideLine(orientation: orientation, pixelPosition: draft.position))
        }
        draft = nil
        refreshGuides()
    }

    @objc private func toggleRulers() {
        isRulerEnabled.toggle()
        refreshViewport()
    }

    private func setComparisonAsset(_ asset: ImageComparisonAsset?) {
        comparisonAsset = asset
        refreshViewport(updateToolbar: false)
    }

    private func perform(_ control: NativeImageToolbar.Control) {
        switch control {
        case .fit: return chooseZoom(.fit)
        case .actual: return chooseZoom(.p100)
        case .rotate: rotationDegrees += 90
        case .horizontalFlip: isFlippedHorizontal.toggle()
        case .verticalFlip: isFlippedVertical.toggle()
        case .compare:
            isCompareMode.toggle()
            if !isCompareMode {
                comparisonDrop.cancel()
                isDropTargeted = false
            }
        case .build: return openImageBuild()
        case .zoom, .rulers, .background: return
        }
        refreshViewport()
    }

    private func openImageBuild() {
        guard let makeImageBuildSheet, !file.path.isEmpty, let window,
              buildSheet == nil, window.attachedSheet == nil else { return }
        let sheet = makeImageBuildSheet(file.path, image)
        buildSheet = sheet
        window.beginSheet(sheet) { [weak self, weak sheet] _ in
            sheet?.orderOut(nil)
            self?.buildSheet = nil
            self?.refreshToolbar()
        }
        refreshToolbar()
    }

    private var comparisonPhotoInfo: NativeImageComparisonView.PhotoInfo? {
        guard let asset = comparisonAsset else { return nil }
        let name = asset.path.map { ($0 as NSString).lastPathComponent } ?? L10n.t("Clipboard Image")
        return .init(title: L10n.format("Compare: %@", name), metadata: asset.metadata)
    }

    // MARK: - 剪贴板与系统 Finder 联动辅助方法

    /// 将当前图片复制到系统剪贴板
    private func copyImageToClipboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
    }

    /// 将当前文件路径复制到系统剪贴板
    private func copyPathToClipboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(file.path, forType: .string)
    }

    /// 将当前图片元数据信息 (格式化文本) 复制到系统剪贴板
    private func copyMetadataInfoToClipboard() {
        let scaleStr = metadata.scaleFactor > 1.0 ? " (@\(Int(metadata.scaleFactor))x)" : ""
        let infoStr = """
        File: \((file.path as NSString).lastPathComponent)
        Dimensions: \(metadata.pixelWidth) × \(metadata.pixelHeight) px
        Resolution: \(metadata.dpiX) DPI\(scaleStr)
        File Size: \(metadata.fileSizeString)
        Path: \(file.path)
        """
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(infoStr, forType: .string)
    }

    /// 用系统默认绑定的外部 App (如 Preview / Photoshop) 打开当前图片
    private func openInDefaultApp() {
        guard !file.path.isEmpty else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: file.path))
    }

    /// 弹窗导出/另存为当前图片文件
    private func exportImage() {
        let savePanel = NSSavePanel()
        savePanel.title = L10n.t("Export Image")
        savePanel.nameFieldStringValue = (file.path as NSString).lastPathComponent
        savePanel.prompt = L10n.t("Export")
        savePanel.begin { [image] response in
            if response == .OK, let targetURL = savePanel.url {
                if let tiffData = image.tiffRepresentation,
                   let bitmap = NSBitmapImageRep(data: tiffData),
                   let pngData = bitmap.representation(using: .png, properties: [:]) {
                    try? pngData.write(to: targetURL)
                }
            }
        }
    }

    private func makeImageContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func item(_ title: String, _ symbol: String? = nil, checked: Bool = false,
                  enabled: Bool = true, action: @escaping () -> Void) -> NSMenuItem {
            let item = NativeMenuAction.item(title: L10n.t(title), checked: checked, action: action)
            item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            item.isEnabled = enabled
            return item
        }
        func submenu(_ title: String, _ symbol: String, _ items: [NSMenuItem]) {
            let child = NSMenu()
            child.autoenablesItems = false
            for item in items { child.addItem(item) }
            let parent = item(title, symbol, action: {})
            parent.action = nil
            parent.submenu = child
            menu.addItem(parent)
        }
        menu.addItem(item("Copy Image", "doc.on.doc", action: copyImageToClipboard))
        menu.addItem(item("Copy Path", "link", action: copyPathToClipboard))
        menu.addItem(.separator())
        menu.addItem(item("Fit View", "arrow.up.left.and.arrow.down.right") { self.chooseZoom(.fit) })
        menu.addItem(item("100% Actual Size", "1.square") { self.chooseZoom(.p100) })
        menu.addItem(.separator())
        menu.addItem(item("Rotate 90° Clockwise", "rotate.right") { self.perform(.rotate) })
        menu.addItem(item("Rotate 90° Counter-Clockwise", "rotate.left") { self.rotationDegrees -= 90; self.refreshViewport() })
        menu.addItem(item(isFlippedHorizontal ? "Reset Flip Horizontal" : "Flip Horizontal",
                          "arrow.left.and.right.righttriangle.left.righttriangle.right.fill") { self.perform(.horizontalFlip) })
        menu.addItem(item(isFlippedVertical ? "Reset Flip Vertical" : "Flip Vertical",
                          "arrow.up.and.down.righttriangle.up.righttriangle.down.fill") { self.perform(.verticalFlip) })
        menu.addItem(.separator())
        submenu("Background Mode", "square.dashed", backgroundMenuItems())
        submenu("Rulers & Guides", "ruler", rulerMenuItems())
        menu.addItem(.separator())
        menu.addItem(item(isCompareMode ? "Exit Compare Mode" : "Compare Mode", "square.split.2x1") { self.perform(.compare) })
        let build = item("Image Build…", enabled: makeImageBuildSheet != nil && !file.path.isEmpty) { self.openImageBuild() }
        let buildIcon = NSImage(named: "ImageBuild")?.copy() as? NSImage
        buildIcon?.size = NSSize(width: 14, height: 14)
        buildIcon?.isTemplate = true
        build.image = buildIcon
        menu.addItem(build)
        menu.addItem(.separator())
        menu.addItem(item("Open in Default App", "arrow.up.forward.app", action: openInDefaultApp))
        menu.addItem(item("Reveal in Finder", "finder") { NSWorkspace.shared.selectFile(self.file.path, inFileViewerRootedAtPath: "") })
        menu.addItem(item("Export Image...", "square.and.arrow.up", action: exportImage))
        menu.addItem(item("Copy Image Info", "info.circle", action: copyMetadataInfoToClipboard))
        menu.addItem(.separator())
        menu.addItem(item("New Browser Tab", "globe") { self.actions.onFocused(); self.actions.onNewBrowserTab(nil) })
        menu.addItem(item("New Browser Pane", "square.split.2x1") { self.actions.onFocused(); self.actions.onNewBrowserPane(nil) })
        menu.addItem(.separator())
        for (edge, title, symbol): (PaneDropEdge, String, String) in [
            (.right, "Split Right", "rectangle.split.2x1"),
            (.left, "Split Left", "rectangle.split.2x1"),
            (.top, "Split Up", "rectangle.split.1x2"),
            (.bottom, "Split Down", "rectangle.split.1x2"),
        ] {
            menu.addItem(item(title, symbol) { self.actions.onFocused(); self.actions.onSplit(edge) })
        }
        return menu
    }

    /// 当前呈现给用户的缩放倍数格式化文本
    private func currentDisplayZoomText(currentScale: CGFloat) -> String {
        if let custom = customZoomScale {
            let percent = Int(round(custom * 100))
            return "\(percent)%"
        } else if zoomOption == .fit {
            let percent = Int(round(currentScale * 100))
            return L10n.format("Fit (%@)", "\(percent)%")
        } else {
            return zoomOption.title
        }
    }

    /// 根据选中的缩放预设选项或滚轮自由数值与容器视口计算实时生效的缩放倍率
    private func computeScale(containerSize: CGSize, baseSize: CGSize) -> CGFloat {
        let base: CGFloat
        if let custom = customZoomScale {
            base = custom
        } else if let ratio = zoomOption.ratio {
            base = ratio
        } else {
            // Fit 自适应模式：保留 32px 安全 Padding 边距，且最大不超过 1.0
            let availableWidth = max(containerSize.width - 32, 1)
            let availableHeight = max(containerSize.height - 32, 1)
            guard baseSize.width > 0 && baseSize.height > 0 else { return 1.0 }
            let fitX = availableWidth / baseSize.width
            let fitY = availableHeight / baseSize.height
            base = min(fitX, fitY, 1.0)
        }
        return base
    }

    private func chooseZoom(_ option: ImageZoomOption, resetPan: Bool = true) {
        zoomOption = option
        customZoomScale = nil
        if resetPan || option == .fit { offset = .zero }
        refreshViewport()
    }

    private func backgroundMenuItems() -> [NSMenuItem] {
        ImageBackgroundMode.allCases.map { mode in
            NativeMenuAction.item(title: mode.title, checked: backgroundMode == mode) { self.setBackgroundMode(mode) }
        }
    }

    private func rulerMenuItems() -> [NSMenuItem] {
        let clear = NativeMenuAction.item(title: L10n.t("Clear All Guides")) { self.guideLines.removeAll(); self.refreshGuides() }
        clear.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        clear.isEnabled = !guideLines.isEmpty
        return [
            NativeMenuAction.item(title: L10n.t("Show Rulers"), checked: isRulerEnabled) { self.toggleRulers() },
            NativeMenuAction.item(title: L10n.t("Show Guides"), checked: isGuidesVisible) { self.isGuidesVisible.toggle(); self.refreshGuides() },
            NativeMenuAction.item(title: L10n.t("Lock Guides"), checked: isGuidesLocked) { self.isGuidesLocked.toggle(); self.refreshGuides() },
            .separator(),
            clear,
        ]
    }

    private func toolbarMenu(for control: NativeImageToolbar.Control) -> NSMenu? {
        let items: [NSMenuItem]
        switch control {
        case .zoom:
            items = ImageZoomOption.allCases.map { option in
                NativeMenuAction.item(title: option.title, checked: customZoomScale == nil && zoomOption == option) {
                    self.chooseZoom(option, resetPan: false)
                }
            }
        case .rulers: items = rulerMenuItems()
        case .background: items = backgroundMenuItems()
        default: return nil
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items { menu.addItem(item) }
        return menu
    }

    private func refreshToolbar() {
        var active: Set<NativeImageToolbar.Control> = []
        if zoomOption == .fit && customZoomScale == nil { active.insert(.fit) }
        if zoomOption == .p100 && customZoomScale == nil { active.insert(.actual) }
        if isFlippedHorizontal { active.insert(.horizontalFlip) }
        if isFlippedVertical { active.insert(.verticalFlip) }
        if isCompareMode { active.insert(.compare) }
        if buildSheet != nil { active.insert(.build) }
        if isRulerEnabled { active.insert(.rulers) }

        toolbar.update(zoom: currentDisplayZoomText(currentScale: currentScale), metadata: metadata,
                       active: active, buildEnabled: makeImageBuildSheet != nil && !file.path.isEmpty)
        rulerCorner.toolTip = L10n.t("Toggle Rulers")
        rulerCorner.setAccessibilityLabel(rulerCorner.toolTip)
    }
}
