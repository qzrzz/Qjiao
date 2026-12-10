import AppKit
import WebKit

/// 使用实际 BrowserTab/WKWebView 和原生浏览器 pane；不访问网络、不修改用户文件。
@main
struct AppKitBrowserTests {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        L10n.shared.setLanguage(.english)
        let browser = BrowserTab(initialFocus: .none, websiteDataStore: .nonPersistent())
        let webView = browser.webView
        let pane = BrowserPaneView(browser: browser)
        var focused = 0
        pane.update(isFocused: true, hasMultiplePanes: false, actions: PaneContentActions(onFocused: { focused += 1 }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.contentView = pane
        pane.layoutSubtreeIfNeeded()
        let descendants = descendants(of: pane)
        precondition(!descendants.contains { String(reflecting: type(of: $0)).hasPrefix("SwiftUI.") })
        precondition(descendants.contains { $0 is NSGlassEffectView })
        precondition(webView.superview === pane)
        precondition(webView.frame.minY == 42)
        let field = descendants.compactMap { $0 as? BrowserAddressTextField }.first!
        precondition(field.usesSingleLineMode)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-native-browser-\(UUID().uuidString).html")
        webView.loadHTMLString("<html><head><title>Native Browser Test</title></head><body>Local content</body></html>", baseURL: base)
        try await waitUntil { browser.title == "Native Browser Test" && !browser.isLoading }
        precondition(browser.errorMessage == nil)
        precondition(field.stringValue == browser.urlString)
        precondition(browser.webView === webView)

        pane.controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification, object: field))
        field.stringValue = "unfinished address"
        webView.loadHTMLString("<html><head><title>Second Local Page</title></head><body>Second</body></html>", baseURL: base.deletingLastPathComponent().appendingPathComponent("second.html"))
        try await waitUntil { browser.title == "Second Local Page" && !browser.isLoading }
        precondition(field.stringValue == "unfinished address", "Background navigation must not replace an active address edit")
        precondition(focused == 1)
        pane.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        precondition(field.stringValue == browser.urlString)

        L10n.shared.setLanguage(.chineseSimplified)
        try await Task.sleep(for: .milliseconds(100))
        precondition(field.placeholderString == L10n.t("Search or enter website name"))
        precondition(descendants.compactMap { $0 as? NSButton }.contains { $0.toolTip == L10n.t("Back") })

        // 换宿主不替换 WKWebView，旧宿主重新布局也不能改变新宿主的页面尺寸。
        let remounted = BrowserPaneView(browser: browser)
        remounted.frame = NSRect(x: 0, y: 0, width: 480, height: 320)
        remounted.update(isFocused: false, hasMultiplePanes: true, actions: PaneContentActions())
        remounted.layoutSubtreeIfNeeded()
        let remountedFrame = webView.frame
        pane.needsLayout = true
        pane.layoutSubtreeIfNeeded()
        precondition(webView.superview === remounted && webView.frame == remountedFrame)
        precondition(browser.title == "Second Local Page")
        remounted.setVisible(false)
        window.orderOut(nil)
        print("PASS: native browser glass/controls, real local WebKit navigation, address editing, localization, stable WebView remount")
    }

    @MainActor
    private static func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(12)
        while !condition() && Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        precondition(condition(), "Local WebKit navigation timed out")
        try await Task.sleep(for: .milliseconds(50))
    }

    @MainActor
    private static func descendants(of view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants(of: $0) } }
}
