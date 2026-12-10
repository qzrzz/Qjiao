import AppKit
import Combine

/// 按文件内容直接挂载对应的 AppKit 窗格。
final class FilePaneSurface: NSView, PaneContentSurface {
    var surfaceView: NSView { self }
    private let file: FileTab
    private let preferences: UserDefaults
    private let makeImageBuildSheet: ImageBuildSheetFactory?
    private var current: (any PaneContentSurface)?
    private enum Route { case hex, text, svg, markdown, unavailable, image }
    private var currentRoute: Route?
    private var observation: AnyCancellable?
    private var pending = false
    private var focused = false
    private var multiple = false
    private var visible = true
    private var actions = PaneContentActions()
    init(file: FileTab, preferences: UserDefaults = .standard, makeImageBuildSheet: ImageBuildSheetFactory? = nil) {
        self.file = file
        self.preferences = preferences
        self.makeImageBuildSheet = makeImageBuildSheet
        super.init(frame: .zero)
        observation = file.objectWillChange.sink { [weak self] in self?.schedule() }
        reconcile()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func schedule() {
        guard !pending else { return }
        pending = true
        Task { @MainActor [weak self] in guard let self else { return }; pending = false; reconcile() }
    }
    private func reconcile() {
        let next: Route
        switch file.content {
        case .hex: next = .hex
        case .text where file.path.lowercased().hasSuffix(".svg"): next = .svg
        case .text where file.isMarkdownFile: next = .markdown
        case .text: next = .text
        case .unavailable: next = .unavailable
        case .image: next = .image
        }
        if currentRoute == next {
            switch file.content {
            case .unavailable(let reason): (current as? UnavailableFilePaneView)?.configure(reason: reason)
            case .image(let image): (current as? ImageFilePaneView)?.configure(image: image)
            default: break
            }
            return
        }
        current?.setVisible(false)
        current?.surfaceView.removeFromSuperview()
        let surface: any PaneContentSurface
        switch next {
        case .hex: surface = HexFilePaneView(file: file)
        case .text: surface = TextFilePaneView(file: file)
        case .svg: surface = TextFilePaneView(file: file, svgPreview: true, preferences: preferences)
        case .markdown: surface = MarkdownFilePaneView(file: file, preferences: preferences)
        case .unavailable:
            if case .unavailable(let reason) = file.content { surface = UnavailableFilePaneView(reason: reason) }
            else { preconditionFailure("Unavailable route requires a reason") }
        case .image:
            guard case .image(let image) = file.content else { preconditionFailure("Image route requires an image") }
            surface = ImageFilePaneView(file: file, image: image, preferences: preferences, makeImageBuildSheet: makeImageBuildSheet)
        }
        current = surface
        currentRoute = next
        addSubview(surface.surfaceView)
        surface.update(isFocused: focused, hasMultiplePanes: multiple, actions: actions)
        surface.setVisible(visible && window != nil)
        needsLayout = true
    }
    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {
        focused = isFocused
        multiple = hasMultiplePanes
        self.actions = actions
        reconcile()
        current?.update(isFocused: isFocused, hasMultiplePanes: hasMultiplePanes, actions: actions)
    }
    func setVisible(_ visible: Bool) { self.visible = visible; current?.setVisible(visible && window != nil) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); current?.setVisible(visible && window != nil) }
    override func layout() { super.layout(); current?.surfaceView.frame = bounds }
}


/// 占位页不创建 NSHostingView，语言变化只更新原生标签。
final class UnavailableFilePaneView: NSView, PaneContentSurface {
    var surfaceView: NSView { self }
    private let icon = NSImageView()
    private let message = NSTextField(wrappingLabelWithString: "")
    private var reason: String
    private var localization: AnyCancellable?
    private var actions = PaneContentActions()

    init(reason: String) {
        self.reason = reason
        super.init(frame: .zero)
        icon.image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 24, weight: .light))
        icon.contentTintColor = .quaternaryLabelColor
        icon.imageScaling = .scaleProportionallyDown
        icon.setAccessibilityElement(false)
        message.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        message.textColor = .tertiaryLabelColor
        message.alignment = .center
        message.isSelectable = false
        addSubview(icon)
        addSubview(message)
        localization = L10n.shared.objectWillChange.sink { [weak self] in
            // objectWillChange 在语言写入前发布，下一次主线程任务读取新词表。
            Task { @MainActor [weak self] in self?.refresh() }
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(reason: String) {
        guard self.reason != reason else { return }
        self.reason = reason
        refresh()
    }
    private func refresh() {
        message.stringValue = L10n.t(reason)
        needsLayout = true
    }
    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {
        self.actions = actions
    }
    func setVisible(_ visible: Bool) {}
    override func mouseDown(with event: NSEvent) { actions.onFocused() }
    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 24)
        let measured = message.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 16
        let height = min(max(16, measured), max(0, bounds.height - 40))
        let top = bounds.midY + (32 + 8 + height) / 2
        icon.frame = NSRect(x: bounds.midX - 16, y: top - 32, width: 32, height: 32)
        message.frame = NSRect(x: 12, y: top - 40 - height, width: width, height: height)
    }
}
