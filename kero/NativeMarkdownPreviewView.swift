import AppKit
import Combine
import WebKit

struct MarkdownPreviewPalette: Equatable {
    var background: String
    var foreground: String
    var secondary: String
    var accent: String
    var codeBackground: String
    var border: String
    var isDark: Bool

    static func make(themeName: String, dark: Bool) -> MarkdownPreviewPalette {
        let palette = EditorPalette.theme(themeName: themeName, dark: dark)
        let secondary = palette.text.blended(withFraction: 0.42, of: palette.background)
            ?? palette.text.withAlphaComponent(0.68)
        let border = palette.text.blended(withFraction: 0.82, of: palette.background)
            ?? palette.text.withAlphaComponent(0.18)
        return MarkdownPreviewPalette(
            background: Theme.hex(palette.background),
            foreground: Theme.hex(palette.text),
            secondary: Theme.hex(secondary),
            accent: Theme.hex(palette.insertionPoint),
            codeBackground: Theme.hex(palette.lineHighlight),
            border: Theme.hex(border),
            isDark: dark
        )
    }
}

/// 持久的原生预览宿主仅订阅文本版本、路径和语言。
final class NativeMarkdownPreviewView: NSView {
    let webView: WKWebView
    private let coordinator: MarkdownPreviewCoordinator
    private let file: FileTab
    private var palette: MarkdownPreviewPalette
    private var subscriptions = Set<AnyCancellable>()
    private var paneVisible = true
    private var active = false
    private var pending = false

    init(file: FileTab, palette: MarkdownPreviewPalette, onOpenURL: @escaping (URL) -> Void) {
        self.file = file
        self.palette = palette
        coordinator = MarkdownPreviewCoordinator(file: file, onOpenURL: onOpenURL)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(coordinator.resources, forURLScheme: MarkdownPreviewResourceHandler.scheme)
        config.userContentController.add(coordinator.scrollBridge, name: MarkdownScrollBridge.messageName)
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(frame: .zero)
        webView.navigationDelegate = coordinator
        webView.allowsMagnification = true
        webView.setValue(false, forKey: "drawsBackground")
        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
        coordinator.attach(webView: webView)
        for publisher in [
            file.$textRevision.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            file.$path.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            L10n.shared.objectWillChange.eraseToAnyPublisher(),
        ] {
            publisher.sink { [weak self] in self?.scheduleUpdate() }.store(in: &subscriptions)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(palette: MarkdownPreviewPalette, onOpenURL: @escaping (URL) -> Void) {
        coordinator.onOpenURL = onOpenURL
        guard self.palette != palette else { return }
        self.palette = palette
        scheduleUpdate()
    }

    func setVisible(_ visible: Bool) {
        paneVisible = visible
        updateActivity()
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateActivity() }
    override func viewDidHide() { super.viewDidHide(); updateActivity() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateActivity() }

    private func updateActivity() {
        let next = paneVisible && window != nil && !isHiddenOrHasHiddenAncestor
        guard active != next else { return }
        active = next
        coordinator.setActive(next)
        if active { update() }
    }

    private func scheduleUpdate() {
        guard active, !pending else { return }
        pending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pending = false
            if active { update() }
        }
    }

    private func update() {
        let value = Int(palette.background, radix: 16) ?? 0
        let color = NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                            green: CGFloat((value >> 8) & 255) / 255,
                            blue: CGFloat(value & 255) / 255, alpha: 1)
        if webView.underPageBackgroundColor != color { webView.underPageBackgroundColor = color }
        coordinator.update(source: file.text, palette: palette, revision: file.textRevision,
                           path: file.path, emptyLabel: L10n.t("Nothing to preview"))
    }
}

@MainActor
private final class MarkdownPreviewCoordinator: NSObject, WKNavigationDelegate {
    let file: FileTab
    var onOpenURL: (URL) -> Void
    let resources = MarkdownPreviewResourceHandler()
    let scrollBridge = MarkdownScrollBridge()
    private weak var webView: WKWebView?
    private var didLoadShell = false
    private struct Payload: Encodable, Equatable {
        var html: String
        var lines: Int
    }
    private var lastPayload: Payload?
    private var active = false
    private var shellNavigation: WKNavigation?
    private var lastPalette: MarkdownPreviewPalette?
    private var lastPath = ""
    private var lastRevision: UInt64 = .max
    private var lastEmptyLabel = ""
    private var updateTask: Task<Void, Never>?

    init(file: FileTab, onOpenURL: @escaping (URL) -> Void) {
        self.file = file
        self.onOpenURL = onOpenURL
        super.init()
        scrollBridge.onLine = { [weak self] line in
            self?.handlePreviewScroll(line)
        }
    }

    func attach(webView: WKWebView) { self.webView = webView }

    func setActive(_ active: Bool) {
        self.active = active
        if active {
            file.markdownPreviewOwner = self
            file.onMarkdownScrollToPreview = { [weak self] line in self?.scrollToLine(line) }
        } else {
            if file.markdownPreviewOwner === self {
                file.markdownPreviewOwner = nil
                file.onMarkdownScrollToPreview = nil
            }
            if let updateTask {
                updateTask.cancel()
                self.updateTask = nil
                lastRevision = .max
            }
        }
    }

    func loadShell(
        _ webView: WKWebView,
        palette: MarkdownPreviewPalette,
        emptyLabel: String = ""
    ) {
        didLoadShell = false
        lastPalette = palette
        let label = emptyLabel.isEmpty ? lastEmptyLabel : emptyLabel
        lastEmptyLabel = label
        shellNavigation = webView.loadHTMLString(
            MarkdownPreviewChrome.html(palette: palette, emptyLabel: label),
            baseURL: MarkdownPreviewResourceHandler.baseURL
        )
    }

    func update(
        source: String,
        palette: MarkdownPreviewPalette,
        revision: UInt64,
        path: String,
        emptyLabel: String
    ) {
        guard let webView else { return }
        if lastPath != path {
            resources.rootDirectory = URL(fileURLWithPath: path).deletingLastPathComponent()
            lastPayload = nil
            lastRevision = .max
            loadShell(webView, palette: palette, emptyLabel: emptyLabel)
        } else {
            if emptyLabel != lastEmptyLabel, didLoadShell { setEmptyLabel(emptyLabel) }
            if lastPalette != palette, didLoadShell { applyTheme(palette) }
            lastEmptyLabel = emptyLabel
            lastPalette = palette
        }
        lastPath = path
        guard revision != lastRevision else { return }
        lastRevision = revision
        updateTask?.cancel()
        let delay: UInt64 = lastPayload == nil ? 0 : 180_000_000
        updateTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return }
            }
            let payload = await Task.detached(priority: .userInitiated) {
                Payload(html: MarkdownHTML.render(source), lines: MarkdownSourceLine.starts(in: source).count)
            }.value
            guard !Task.isCancelled, let self, active else { return }
            updateTask = nil
            guard lastPayload != payload else { return }
            lastPayload = payload
            if didLoadShell { setHTML(payload) }
        }
    }

    private func setHTML(_ content: Payload) {
        guard let webView else { return }
        guard let payload = encodeJSON(content) else { return }
        webView.evaluateJavaScript("window.__qjiaoSetMarkdown(\(payload))") { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.active, self.file.markdownPreviewOwner === self else { return }
                self.file.emitMarkdownEditorVisibleLine?()
            }
        }
    }

    private func scrollToLine(_ line: Double) {
        guard active, file.markdownPreviewOwner === self, didLoadShell, let webView, let payload = encodeJSON(line) else { return }
        file.beginMarkdownScrollEchoSuppression()
        webView.evaluateJavaScript("window.__qjiaoScrollToLine(\(payload))")
    }

    private func handlePreviewScroll(_ line: Double) {
        guard active, file.markdownPreviewOwner === self, !file.isMarkdownScrollEchoSuppressed else { return }
        file.beginMarkdownScrollEchoSuppression()
        file.onMarkdownScrollToEditor?(line)
    }

    private func applyTheme(_ palette: MarkdownPreviewPalette) {
        guard let webView,
              let payload = encodeJSON(palette.cssVariables)
        else { return }
        webView.evaluateJavaScript("window.__qjiaoSetTheme(\(payload))")
    }

    private func setEmptyLabel(_ label: String) {
        guard let webView, let payload = encodeJSON(label) else { return }
        webView.evaluateJavaScript("window.__qjiaoSetEmpty(\(payload))")
    }

    private func encodeJSON(_ value: some Encodable) -> String? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigation === shellNavigation else { return }
        didLoadShell = true
        if let palette = lastPalette { applyTheme(palette) }
        setEmptyLabel(lastEmptyLabel)
        if let payload = lastPayload { setHTML(payload) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        didLoadShell = false
        if let palette = lastPalette {
            loadShell(webView, palette: palette, emptyLabel: lastEmptyLabel)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .linkActivated {
            decisionHandler(.cancel)
            if active, let url = navigationAction.request.url {
                onOpenURL(url)
            }
            return
        }
        decisionHandler(.allow)
    }
}

/// 预览滚动把当前源码行回传给编辑器。
private final class MarkdownScrollBridge: NSObject, WKScriptMessageHandler {
    static let messageName = "qjiaoMarkdownScroll"
    var onLine: ((Double) -> Void)?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        let line: Double
        if let value = message.body as? Double {
            line = value
        } else if let value = message.body as? NSNumber {
            line = value.doubleValue
        } else {
            return
        }
        onLine?(line)
    }
}

/// 把预览里的相对图片映射到 Markdown 文件所在目录。
/// WebKit 可能在后台线程回调，因此不能落在默认 MainActor 隔离上。
private final class MarkdownPreviewResourceHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    static let scheme = "qjiao-md"
    static let baseURL = URL(string: "\(scheme)://preview/")!

    private let lock = NSLock()
    private var storedRoot = URL(fileURLWithPath: "/")
    var rootDirectory: URL {
        get { lock.withLock { storedRoot } }
        set { lock.withLock { storedRoot = newValue } }
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(
                NSError(domain: NSURLErrorDomain, code: NSURLErrorBadURL)
            )
            return
        }
        guard let target = localFile(for: url) else {
            if url.path == "/" || url.path.isEmpty {
                let data = Data()
                let response = URLResponse(
                    url: url,
                    mimeType: "text/html",
                    expectedContentLength: 0,
                    textEncodingName: "utf-8"
                )
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(data)
                urlSchemeTask.didFinish()
                return
            }
            urlSchemeTask.didFailWithError(
                NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist)
            )
            return
        }
        guard let data = try? Data(contentsOf: target) else {
            urlSchemeTask.didFailWithError(
                NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist)
            )
            return
        }
        let mime = mimeType(for: target.pathExtension)
        let response = URLResponse(
            url: url,
            mimeType: mime,
            expectedContentLength: data.count,
            textEncodingName: nil
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    /// 把 `qjiao-md://preview/assets/foo%20bar.png` 解到 Markdown 目录下的真实文件。
    private func localFile(for requestURL: URL) -> URL? {
        var relative = requestURL.path(percentEncoded: false)
        if relative.hasPrefix("/") {
            relative = String(relative.dropFirst())
        }
        if relative.isEmpty { return nil }
        if let decoded = relative.removingPercentEncoding {
            relative = decoded
        }
        let target = URL(fileURLWithPath: relative, relativeTo: rootDirectory)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let root = rootDirectory.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard target.path == root.path || target.path.hasPrefix(rootPath) else {
            return nil
        }
        return target
    }

    private func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "bmp": return "image/bmp"
        case "ico": return "image/x-icon"
        default: return "application/octet-stream"
        }
    }
}

private enum MarkdownPreviewChrome {
    static func html(palette: MarkdownPreviewPalette, emptyLabel: String) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          :root { \(palette.cssDeclarations) }
          html, body {
            margin: 0;
            padding: 0;
            background: var(--md-bg);
            color: var(--md-fg);
            font: 14px/1.65 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
            -webkit-font-smoothing: antialiased;
          }
          #content {
            box-sizing: border-box;
            max-width: 860px;
            margin: 0 auto;
            padding: 20px 28px 48px;
            overflow-wrap: anywhere;
          }
          #content:empty::before {
            content: attr(data-empty);
            color: var(--md-muted);
          }
          h1, h2, h3, h4, h5, h6 {
            line-height: 1.3;
            font-weight: 650;
            margin: 1.4em 0 0.6em;
          }
          h1 { font-size: 1.85em; border-bottom: 1px solid var(--md-border); padding-bottom: 0.3em; }
          h2 { font-size: 1.45em; border-bottom: 1px solid var(--md-border); padding-bottom: 0.25em; }
          h3 { font-size: 1.2em; }
          p, ul, ol, blockquote, pre, table { margin: 0 0 1em; }
          a {
            color: var(--md-accent);
            text-decoration: underline;
            text-underline-offset: 0.18em;
          }
          a:hover { filter: brightness(1.18); }
          ul, ol { padding-left: 1.6em; }
          li { margin: 0.2em 0; }
          li input[type="checkbox"] { margin-right: 0.4em; }
          blockquote {
            margin-left: 0;
            padding: 0.1em 0 0.1em 0.9em;
            border-left: 3px solid var(--md-accent);
            color: var(--md-muted);
          }
          code {
            font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
            font-size: 0.9em;
            background: var(--md-code);
            padding: 0.12em 0.35em;
            border-radius: 4px;
          }
          pre {
            background: var(--md-code);
            border: 1px solid var(--md-border);
            border-radius: 8px;
            padding: 12px 14px;
            overflow: auto;
          }
          pre code { background: none; padding: 0; font-size: 12px; line-height: 1.55; }
          img { max-width: 100%; height: auto; }
          hr { border: 0; border-top: 1px solid var(--md-border); margin: 1.6em 0; }
          table { border-collapse: collapse; width: 100%; display: block; overflow: auto; }
          th, td {
            border: 1px solid var(--md-border);
            padding: 6px 10px;
          }
          th { background: var(--md-code); font-weight: 600; }
          del { color: var(--md-muted); }
        </style>
        </head>
        <body>
        <article id="content" data-empty="\(MarkdownHTML.escapeAttribute(emptyLabel))"></article>
        <script>
          window.__qjiaoTotalLines = 1;
          window.__qjiaoSuppressScroll = false;
          function codeLineElements() {
            return Array.from(document.querySelectorAll("[data-line]")).filter(el => {
              return !el.querySelector("[data-line]");
            }).map(el => ({
              line: Number(el.getAttribute("data-line")),
              top: el.getBoundingClientRect().top + window.scrollY
            })).filter(item => Number.isFinite(item.line))
              .sort((a, b) => a.line - b.line || a.top - b.top);
          }
          function maxScrollY() {
            return Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
          }
          function scrollToSourceLine(line) {
            const els = codeLineElements();
            if (!els.length) return;
            const maxY = maxScrollY();
            const total = window.__qjiaoTotalLines || els[els.length - 1].line;
            if (line <= els[0].line) {
              window.scrollTo(window.scrollX, 0);
              return;
            }
            if (line >= total) {
              window.scrollTo(window.scrollX, maxY);
              return;
            }
            let prev = els[0];
            let next = null;
            for (let i = 1; i < els.length; i++) {
              if (els[i].line > line) { next = els[i]; break; }
              prev = els[i];
            }
            if (!next) {
              const span = Math.max(maxY - prev.top, 1e-6);
              const t = Math.min(Math.max((line - prev.line) / Math.max(total - prev.line, 1e-6), 0), 1);
              window.scrollTo(window.scrollX, Math.max(0, Math.min(maxY, prev.top + span * t)));
              return;
            }
            const span = Math.max(next.line - prev.line, 1e-6);
            const t = (line - prev.line) / span;
            const y = prev.top + (next.top - prev.top) * t;
            window.scrollTo(window.scrollX, Math.max(0, Math.min(maxY, y)));
          }
          function sourceLineForViewport() {
            const y = window.scrollY;
            const maxY = maxScrollY();
            const els = codeLineElements();
            if (!els.length) return 1;
            const total = window.__qjiaoTotalLines || els[els.length - 1].line;
            if (y <= 1) return els[0].line;
            if (maxY > 0 && y >= maxY - 2) return total;
            let prev = els[0];
            let next = null;
            for (let i = 1; i < els.length; i++) {
              if (els[i].top > y + 0.5) { next = els[i]; break; }
              prev = els[i];
            }
            if (!next) {
              const span = Math.max(maxY - prev.top, 1e-6);
              const t = Math.min(Math.max((y - prev.top) / span, 0), 1);
              return prev.line + (total - prev.line) * t;
            }
            const span = Math.max(next.top - prev.top, 1e-6);
            const t = Math.min(Math.max((y - prev.top) / span, 0), 1);
            return prev.line + (next.line - prev.line) * t;
          }
          window.__qjiaoSetMarkdown = function(payload) {
            const html = payload && payload.html != null ? payload.html : (payload || "");
            if (payload && payload.lines) window.__qjiaoTotalLines = payload.lines;
            const el = document.getElementById("content");
            el.innerHTML = html || "";
          };
          window.__qjiaoScrollToLine = function(line) {
            window.__qjiaoSuppressScroll = true;
            scrollToSourceLine(line);
            setTimeout(function() { window.__qjiaoSuppressScroll = false; }, 140);
          };
          window.__qjiaoSetTheme = function(vars) {
            const root = document.documentElement;
            Object.keys(vars || {}).forEach(key => root.style.setProperty(key, vars[key]));
            document.body.style.background = vars["--md-bg"] || "";
            document.body.style.color = vars["--md-fg"] || "";
          };
          window.__qjiaoSetEmpty = function(label) {
            const el = document.getElementById("content");
            if (el) el.setAttribute("data-empty", label || "");
          };
          let scrollFrame = 0;
          window.addEventListener("scroll", function() {
            if (window.__qjiaoSuppressScroll) return;
            if (scrollFrame) cancelAnimationFrame(scrollFrame);
            scrollFrame = requestAnimationFrame(function() {
              scrollFrame = 0;
              const line = sourceLineForViewport();
              try {
                window.webkit.messageHandlers.qjiaoMarkdownScroll.postMessage(line);
              } catch (e) {}
            });
          }, { passive: true });
        </script>
        </body>
        </html>
        """
    }
}

private extension MarkdownPreviewPalette {
    var cssVariables: [String: String] {
        [
            "--md-bg": "#\(background)",
            "--md-fg": "#\(foreground)",
            "--md-muted": "#\(secondary)",
            "--md-accent": "#\(accent)",
            "--md-code": "#\(codeBackground)",
            "--md-border": "#\(border)",
        ]
    }

    var cssDeclarations: String {
        cssVariables.map { "\($0.key): \($0.value);" }.joined(separator: " ")
    }
}
