import AppKit
import Combine
import PierreDiffsSwift

/// DiffTab 持有 WebKit，AppKit 外观和实际渲染输入变化才更新页面。
final class DiffWebHostView: NSView {
    private let model: DiffWebModel
    private let renderer: PierreMultiDiffWebView
    private var subscriptions = Set<AnyCancellable>()
    private var pending = false

    init(model: DiffWebModel) {
        self.model = model
        renderer = PierreMultiDiffWebView(
            onFileEditChange: { [weak model] id, content in model?.onFileEditChange?(id, content) },
            onFileEditComplete: { [weak model] id, content in model?.onFileEditComplete?(id, content) },
            onReady: { [weak model] in model?.isReady = true }
        )
        super.init(frame: .zero)
        addSubview(renderer)
        let settings = AppSettings.shared
        let preferences = DiffViewPreferences.shared
        for publisher in [
            model.objectWillChange.eraseToAnyPublisher(),
            settings.$fontFamily.map { _ in () }.eraseToAnyPublisher(),
            settings.$fontSize.map { _ in () }.eraseToAnyPublisher(),
            preferences.objectWillChange.eraseToAnyPublisher(),
        ] {
            publisher.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { scheduleUpdate() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        scheduleUpdate()
    }

    override func layout() {
        super.layout()
        let firstLayout = renderer.bounds.isEmpty && !bounds.isEmpty
        renderer.frame = bounds
        if firstLayout { scheduleUpdate() }
    }

    private func scheduleUpdate() {
        guard !pending else { return }
        pending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pending = false
            updateRenderer()
        }
    }

    private func updateRenderer() {
        // Pierre 需要实际视口来初始化虚拟列表。
        guard window != nil, !renderer.bounds.isEmpty else { return }
        let preferences = DiffViewPreferences.shared
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        renderer.update(
            files: [PierreDiffFile(id: model.fileID, name: model.fileName,
                                   oldContents: model.oldContent, newContents: model.newContent,
                                   isEditable: model.canEdit && preferences.prefersEditing)],
            dark: dark,
            diffStyle: preferences.diffStyle,
            overflowMode: model.overflowMode,
            renderOptions: DiffViewerFont.renderOptions(settings: AppSettings.shared)
        )
    }
}

/// 为 WebKit Diff 生成与终端设置一致的字体配置。
private enum DiffViewerFont {
    static func renderOptions(settings: AppSettings) -> PierreDiffRenderOptions {
        let usesBundledFont =
            settings.fontFamily.isEmpty || settings.fontFamily == TerminalFont.bundledFamily
        return PierreDiffRenderOptions(
            font: .bundled(
                familyName: usesBundledFont
                    ? TerminalFont.bundledFamily
                    : settings.fontFamily,
                faces: usesBundledFont ? bundledFaces : [],
                sizePoints: settings.fontSize
            )
        )
    }

    /// WebKit 内容进程看不到仅在主进程注册的字体，因此将内置字形嵌入渲染配置。
    private static let bundledFaces: [PierreDiffFontFace] = {
        [
            ("JetBrainsMono-Regular", "400", "normal"),
            ("JetBrainsMono-Bold", "700", "normal"),
            ("JetBrainsMono-Italic", "400", "italic"),
            ("JetBrainsMono-BoldItalic", "700", "italic"),
        ].compactMap { resource, weight, style in
            PierreDiffFontFace.load(
                family: TerminalFont.bundledFamily,
                resource: resource,
                extension: "ttf",
                weight: weight,
                style: style
            )
        }
    }()
}
