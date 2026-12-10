import AppKit
import WebKit

/// 原生 WKWebView 入口，沿用上游渲染、补丁更新与编辑回调。
@MainActor
public final class PierreMultiDiffWebView: WKWebView {
    private let bridge: DiffWebViewCoordinator

    public init(
        onFileEditChange: ((String, String) -> Void)? = nil,
        onFileEditComplete: ((String, String) -> Void)? = nil,
        onReady: (() -> Void)? = nil
    ) {
        bridge = DiffWebViewCoordinator(
            onFileEditChange: onFileEditChange,
            onFileEditComplete: onFileEditComplete,
            onReady: onReady
        )
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(bridge, name: "diffBridge")
        super.init(frame: .zero, configuration: configuration)
        navigationDelegate = bridge
        allowsMagnification = true
        setValue(false, forKey: "drawsBackground")
        bridge.webView = self
        loadHTMLString(DiffHTMLTemplate.generateHTML(), baseURL: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func update(
        files: [PierreDiffFile],
        dark: Bool,
        diffStyle: DiffStyle,
        overflowMode: OverflowMode,
        renderOptions: PierreDiffRenderOptions
    ) {
        let theme = dark ? "dark" : "light"
        let oldOptions = bridge.lastRenderOptions
        var oldOptionsWithNewFont = oldOptions
        oldOptionsWithNewFont?.font = renderOptions.font
        let fullRender = bridge.lastFiles != files || oldOptionsWithNewFont != renderOptions

        if fullRender {
            bridge.lastFiles = files
            bridge.renderFiles(files, theme: theme, diffStyle: diffStyle, overflowMode: overflowMode, renderOptions: renderOptions)
        } else {
            if bridge.lastDiffStyle != diffStyle { bridge.setDiffStyle(diffStyle) }
            if bridge.lastOverflowMode != overflowMode { bridge.setOverflow(overflowMode) }
            if bridge.lastTheme != theme { bridge.setTheme(theme) }
            if oldOptions?.font != renderOptions.font { bridge.setFont(renderOptions.font) }
        }
        bridge.lastDiffStyle = diffStyle
        bridge.lastOverflowMode = overflowMode
        bridge.lastTheme = theme
        bridge.lastRenderOptions = renderOptions
    }
}
