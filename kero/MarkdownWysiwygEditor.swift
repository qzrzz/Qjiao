//
//  MarkdownWysiwygEditor.swift
//  kero
//
//  Markdown 所见即所得编辑器：基于 nodes-app/swift-markdown-engine 的原生
//  TextKit 2 编辑器（MarkdownEngine + MarkdownEngineCodeBlocks）。文本仍写回
//  FileTab，复用脏标记 / 自动保存 / 外部冲突与滚动持久化。
//

import AppKit
import MarkdownEngine
import MarkdownEngineCodeBlocks
import Combine

/// Markdown 文件的编辑模式：所见即所得，或源码编辑（可叠加预览）。
enum MarkdownEditorMode: String, CaseIterable, Identifiable {
    case wysiwyg
    case source

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wysiwyg: return L10n.t("WYSIWYG")
        case .source: return L10n.t("Source")
        }
    }

    var systemImage: String {
        switch self {
        case .wysiwyg: return "doc.richtext"
        case .source: return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// 切到该模式按钮的提示文案。
    var switchToTooltip: String {
        switch self {
        case .wysiwyg: return L10n.t("Show WYSIWYG Editor")
        case .source: return L10n.t("Show Source Editor")
        }
    }

    var other: MarkdownEditorMode {
        self == .wysiwyg ? .source : .wysiwyg
    }
}

/// 引擎级共享对象：HighlighterSwiftBridge 初始化较重，全局复用一份；
/// 本地图片 Provider 按 Markdown 目录缓存，避免每次 body 求值都重建。
@MainActor
enum MarkdownEditorSupport {
    static let highlighter = HighlighterSwiftBridge()

    private static var imageProviders: [String: MarkdownLocalImageProvider] = [:]

    static func imageProvider(for directory: URL) -> MarkdownLocalImageProvider {
        let key = directory.standardizedFileURL.path
        if let existing = imageProviders[key] { return existing }
        let provider = MarkdownLocalImageProvider(markdownDirectory: directory)
        imageProviders[key] = provider
        return provider
    }
}

/// 把 `![](assets/…)` 等本地图片解析为 NSImage；不联网。
struct MarkdownLocalImageProvider: EmbeddedImageProvider {
    let markdownDirectory: URL

    func image(for reference: EmbeddedImageRequest) -> NSImage? {
        guard let url = Self.resolve(reference.name, relativeTo: markdownDirectory) else {
            return nil
        }
        return NSImage(contentsOf: url)
    }

    /// 以 `assets/`（否则 Markdown 所在目录）的修改时间作为缓存指纹，
    /// 图片增删时让引擎的图片缓存失效。
    func fingerprint() -> AnyHashable {
        let assets = markdownDirectory.appendingPathComponent("assets", isDirectory: true)
        let probe = FileManager.default.fileExists(atPath: assets.path)
            ? assets
            : markdownDirectory
        let date = (try? probe.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
        return date?.timeIntervalSince1970 ?? 0
    }

    /// 解析 Markdown 图片 URL：相对路径按 Markdown 目录，支持 `file://` 与绝对路径。
    /// `http(s)` / `data:` 一律返回 nil（不加载远程资源）。
    static func resolve(_ raw: String, relativeTo directory: URL) -> URL? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        // 去掉可选的 Markdown 标题：`assets/a.png "标题"` / `'标题'`
        if let space = name.firstIndex(of: " "), space != name.startIndex {
            name = String(name[..<space])
        }
        // 尖括号包裹的 URL
        if name.hasPrefix("<"), name.hasSuffix(">"), name.count > 2 {
            name = String(name.dropFirst().dropLast())
        }
        let lowered = name.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://")
            || lowered.hasPrefix("data:") || lowered.hasPrefix("mailto:")
        {
            return nil
        }
        if lowered.hasPrefix("file://"), let url = URL(string: name) {
            return url
        }
        guard name.hasPrefix("/") == false else {
            return URL(fileURLWithPath: name)
        }
        let decoded = name.removingPercentEncoding ?? name
        let target = URL(fileURLWithPath: decoded, relativeTo: directory)
            .standardizedFileURL
        return target
    }
}

/// SwiftUI 包装的 WYSIWYG Markdown 编辑器。
/// 持有引擎对象与编辑器生命周期，直接操作本窗格的 NSTextView。
final class NativeMarkdownWysiwygView: NSView {
    let file: FileTab
    let palette: EditorPalette
    private var engine: NativeTextViewWrapper?
    private var coordinator: NativeTextViewCoordinator?
    private(set) var scrollView: NSScrollView?
    private var subscriptions = Set<AnyCancellable>()
    private var visible = true
    private var active = false
    private var focused = false
    private var needsInitialUpdate = true
    private var scheduled = false
    var onFocused: () -> Void = {}

    init(file: FileTab, palette: EditorPalette, font: NSFont) {
        self.file = file
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = palette.background.cgColor
        let input = NativeTextViewWrapper(
            text: MarkdownEditorBinding(get: { [weak file] in file?.text ?? "" },
                                       set: { [weak self] text in self?.acceptEdit(text) }),
            configuration: configuration,
            fontName: font.fontName,
            fontSize: font.pointSize,
            documentId: file.path,
            onPasteImage: { [weak file] pasteboard in
                guard let file else { return nil }
                return MarkdownImageInsert.snippet(from: pasteboard, markdownPath: file.path)
            },
            onPersistScrollOffset: { [weak self] _, offset in
                guard let self, file.markdownEditorOwner === self else { return }
                file.editorState.scrollY = Double(offset)
            },
            restoreScrollOffset: { [weak file] _ in file?.editorState.scrollY.map { CGFloat($0) } }
        )
        engine = input
        let coordinator = input.makeCoordinator()
        self.coordinator = coordinator
        let scroll = input.makeScrollView(coordinator: coordinator)
        scrollView = scroll
        addSubview(scroll)
        NativeTextViewWrapper.setFocusHandler(in: scroll) { [weak self] in
            guard let self, active else { return }
            file.markdownEditorOwner = self
            onFocused()
        }
        for publisher in [
            file.$textRevision.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            file.$path.dropFirst().map { _ in () }.eraseToAnyPublisher(),
        ] {
            publisher.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var textView: NSTextView? {
        scrollView.flatMap { NativeTextViewWrapper.textView(in: $0) }
    }
    func configure(focused: Bool, font: NSFont, onFocused: @escaping () -> Void) {
        self.onFocused = onFocused
        if engine?.fontName != font.fontName || engine?.fontSize != font.pointSize {
            engine?.fontName = font.fontName
            engine?.fontSize = font.pointSize
            scheduleUpdate()
        }
        let newlyFocused = focused && !self.focused
        self.focused = focused
        if newlyFocused { scheduleFocus() }
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        updateActivity()
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateActivity() }
    override func viewDidHide() { super.viewDidHide(); updateActivity() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateActivity() }
    override func layout() {
        super.layout()
        scrollView?.frame = bounds
        if needsInitialUpdate { scheduleUpdate() }
    }
    private func updateActivity() {
        let next = visible && window != nil && !isHiddenOrHasHiddenAncestor
        guard next != active else { return }
        if next {
            active = true
            file.markdownEditorOwner = self
            scheduleUpdate()
            scheduleFocus()
        } else {
            if file.markdownEditorOwner === self {
                if textView?.hasMarkedText() == true { textView?.unmarkText() }
                if let scrollView, let coordinator {
                    NativeTextViewWrapper.persistScrollOffset(scrollView, coordinator: coordinator)
                }
                file.markdownEditorOwner = nil
            }
            active = false
        }
    }
    private func acceptEdit(_ text: String) {
        guard active, file.markdownEditorOwner === self, text != file.text else { return }
        file.text = text
        file.refreshDirtyState()
        file.noteTextChanged()
    }
    private func scheduleFocus() {
        guard active, focused else { return }
        Task { @MainActor [weak self] in
            guard let self, active, focused, let textView,
                  window?.firstResponder !== textView else { return }
            window?.makeFirstResponder(textView)
        }
    }
    private func scheduleUpdate() {
        guard active, !scheduled else { return }
        scheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            scheduled = false
            guard active, let scrollView, !scrollView.bounds.isEmpty, let coordinator,
                  var input = engine else { return }
            if input.documentId != file.path {
                input.documentId = file.path
                input.configuration = configuration
                engine = input
            }
            needsInitialUpdate = false
            input.updateScrollView(scrollView, coordinator: coordinator)
        }
    }

    private var configuration: MarkdownEditorConfiguration {
        var config = MarkdownEditorConfiguration.default
        config.theme = theme
        config.services = MarkdownEditorServices(
            images: MarkdownEditorSupport.imageProvider(
                for: URL(fileURLWithPath: file.path).deletingLastPathComponent()
            ),
            syntaxHighlighter: MarkdownEditorSupport.highlighter
        )
        config.heightBehavior = .scrolls
        config.rawSourceMode = false
        // 始终显示 Markdown 语法标记（Qjiao 对引擎的补丁），便于直接编辑源码。
        config.revealMarkers = true
        // 链接与普通文本一样点击即编辑，仅 ⌘/⌃ + 点击才跳转。
        config.linksRequireModifierClick = true
        // 缩小标题字号，降低与正文的大小落差。
        config.headings.fontMultipliers = [1.5, 1.3, 1.15, 1.05, 1.0, 0.95]
        // 左右页边距 20pt。
        config.textInsets = TextInsets(horizontal: 20)
        // Markdown 源码使用直引号，关闭智能替换与拼写标记。
        config.spellChecking = SpellCheckingPolicy(
            continuousSpellChecking: false,
            grammarChecking: false,
            automaticSpellingCorrection: false,
            automaticQuoteSubstitution: false
        )
        return config
    }

    private var theme: MarkdownEditorTheme {
        let palette = palette
        let accent = palette.insertionPoint
        var theme = MarkdownEditorTheme()
        theme.bodyText = palette.text
        theme.mutedText = palette.gutterText
        theme.disabledText = palette.gutterText.withAlphaComponent(0.55)
        theme.headingMarker = accent
        theme.link = accent
        theme.incompleteLink = accent.withAlphaComponent(0.75)
        theme.findMatchHighlight = accent.withAlphaComponent(0.28)
        theme.findCurrentMatchHighlight = accent.withAlphaComponent(0.5)
        theme.strikethroughColor = palette.text
        theme.highlightColor = accent.withAlphaComponent(0.35)
        theme.latexLightModeText = .black
        theme.latexDarkModeText = .white
        return theme
    }

}
