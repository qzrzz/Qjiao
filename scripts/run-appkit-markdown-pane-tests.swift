import AppKit
import WebKit
import STTextView

@main
struct AppKitMarkdownPaneTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run() } catch { fatalError("Markdown pane: \(error)") }
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                app.postEvent(event, atStart: true)
            }
        }
        app.run()
    }

    static func run() async throws {
        let name = "qjiao-markdown-pane-\(UUID())"
        let preferences = UserDefaults(suiteName: name)!
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".md")
        defer {
            preferences.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: path)
        }
        try "# Title".write(to: path, atomically: true, encoding: .utf8)
        let file = FileTab(path: path.path)
        let routed = FilePaneSurface(file: file, preferences: preferences)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 420), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = routed
        window.orderBack(nil)
        routed.layoutSubtreeIfNeeded()
        let pane = routed.subviews.first as! MarkdownFilePaneView
        precondition(pane.mode == .wysiwyg && pane.wysiwyg != nil && pane.source == nil && pane.preview == nil)

        pane.modeButton.onInvoke()
        let source = pane.source!
        precondition(pane.mode == .source && pane.wysiwyg == nil)
        source.textView.insertText("Updated ", replacementRange: NSRange(location: 2, length: 0))
        precondition(file.text == "# Updated Title")
        pane.previewButton.onInvoke()
        let preview = pane.preview!
        let web = preview.webView
        routed.layoutSubtreeIfNeeded()
        let splitter = pane.subviews.compactMap { $0 as? FilePreviewSplitHandle }.first!
        precondition(!splitter.isHidden && preview.frame.minX == splitter.frame.maxX)
        let initialWidth = source.frame.width
        let point = splitter.convert(NSPoint(x: 3, y: 12), to: nil)
        func mouse(_ type: NSEvent.EventType, x: CGFloat, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: point.y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        splitter.mouseDown(with: mouse(.leftMouseDown, x: point.x))
        splitter.mouseDragged(with: mouse(.leftMouseDragged, x: point.x + 45))
        precondition(source.frame.width > initialWidth)
        precondition(preferences.object(forKey: "markdownPreviewSplitFraction") == nil)
        splitter.mouseUp(with: mouse(.leftMouseUp, x: point.x + 45))
        precondition(preferences.double(forKey: "markdownPreviewSplitFraction") > 0.5)
        splitter.mouseDown(with: mouse(.leftMouseDown, x: point.x, clicks: 2))
        precondition(preferences.double(forKey: "markdownPreviewSplitFraction") == 0.5)

        window.setContentSize(NSSize(width: 220, height: 260))
        routed.layoutSubtreeIfNeeded()
        precondition(preview.frame.maxX <= pane.bounds.maxX && source.frame.width > 0 && preview.frame.width > 0)
        pane.previewButton.onInvoke()
        precondition(preview.isHidden && file.onMarkdownScrollToPreview == nil)
        pane.previewButton.onInvoke()
        precondition(!preview.isHidden && pane.preview?.webView === web && pane.source === source)
        pane.modeButton.onInvoke()
        routed.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        precondition(pane.wysiwyg?.textView?.string == "# Updated Title")
        precondition(preview.isHidden && pane.preview?.webView === web)
        pane.modeButton.onInvoke()
        precondition(pane.source?.textView.text == "# Updated Title")
        precondition(!preview.isHidden && pane.preview?.webView === web)
        AppSettings.shared.showEditorStatusBar = false
        AppSettings.shared.objectWillChange.send()
        try await Task.sleep(for: .milliseconds(30))
        let glass = pane.subviews.compactMap { $0 as? NSGlassEffectView }.first!
        precondition(!glass.isHidden && pane.modeButton.isDescendant(of: glass) && pane.previewButton.isDescendant(of: glass))
        window.close()
        print("PASS: native Markdown route, mode handoff, persistent preview, split drag/reset, compact geometry and glass controls")
    }
}
