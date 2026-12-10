import AppKit
import WebKit

@main
struct AppKitMarkdownPreviewTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run() } catch { fatalError("Markdown preview: \(error)") }
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                app.postEvent(event, atStart: true)
            }
        }
        app.run()
    }

    static func waitFor(_ web: WKWebView, _ expression: String, equals expected: String) async throws {
        for _ in 0..<100 {
            let value = try? await web.evaluateJavaScript(expression) as? String
            if value == expected { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        fatalError("Timed out waiting for \(expected)")
    }

    static func run() async throws {
        L10n.shared.setLanguage(.english)
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("qjiao-markdown-\(UUID())")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }

        let original = temporary.appendingPathComponent("original.md")
        try "# Original".write(to: original, atomically: true, encoding: .utf8)
        let file = FileTab(path: original.path)
        var palette = MarkdownPreviewPalette(background: "ffffff", foreground: "101010", secondary: "444444",
                                             accent: "0000ff", codeBackground: "eeeeee", border: "dddddd", isDark: false)
        let preview = NativeMarkdownPreviewView(file: file, palette: palette, onOpenURL: { _ in })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = preview
        window.orderBack(nil)
        let web = preview.webView
        let heading = "document.querySelector('h1')?.textContent ?? ''"
        try await waitFor(web, heading, equals: "Original")
        precondition(file.onMarkdownScrollToPreview != nil)

        file.text = "# Superseded"
        file.noteTextChanged()
        try await Task.sleep(for: .milliseconds(30))
        file.text = "# Latest"
        file.noteTextChanged()
        palette.foreground = "abcdef"
        preview.configure(palette: palette, onOpenURL: { _ in })
        try await waitFor(web, heading, equals: "Latest")
        try await waitFor(web, "getComputedStyle(document.body).getPropertyValue('--md-fg').trim()", equals: "#abcdef")
        precondition(preview.webView === web)

        preview.setVisible(false)
        precondition(file.onMarkdownScrollToPreview == nil)
        file.text = "# While hidden"
        file.noteTextChanged()
        try await Task.sleep(for: .milliseconds(300))
        let hiddenHeading = try await web.evaluateJavaScript(heading) as? String
        precondition(hiddenHeading == "Latest")
        preview.setVisible(true)
        try await waitFor(web, heading, equals: "While hidden")

        let destination = temporary.appendingPathComponent("moved")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let renamed = destination.appendingPathComponent("renamed.md")
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9XQAAAAASUVORK5CYII=")!
        try png.write(to: destination.appendingPathComponent("pixel.png"))
        try FileManager.default.moveItem(at: original, to: renamed)
        file.updatePath(renamed.path)
        file.text = "# Renamed\n\n![Pixel](pixel.png)"
        file.noteTextChanged()
        try await waitFor(web, heading, equals: "Renamed")
        try await waitFor(web, "String(document.querySelector('img')?.naturalWidth ?? 0)", equals: "1")
        L10n.shared.setLanguage(.chineseSimplified)
        try await waitFor(web, "document.querySelector('#content')?.dataset.empty ?? ''",
                          equals: L10n.t("Nothing to preview"))
        precondition(preview.webView === web)
        // 新宿主先接管滚动回调时，旧宿主的拆除不会清除新回调。
        let second = NativeMarkdownPreviewView(file: file, palette: palette, onOpenURL: { _ in })
        let secondWindow = NSWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
        secondWindow.isReleasedWhenClosed = false
        secondWindow.contentView = second
        secondWindow.orderBack(nil)
        preview.setVisible(false)
        precondition(file.onMarkdownScrollToPreview != nil)
        second.setVisible(false)
        precondition(file.onMarkdownScrollToPreview == nil)
        secondWindow.close()
        window.close()
        print("PASS: native Markdown preview, coalesced edits, palette, hidden updates, rename, relative image, localization and scroll ownership")
    }
}
