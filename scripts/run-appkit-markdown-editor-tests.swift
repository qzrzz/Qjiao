import AppKit

@main
struct AppKitMarkdownEditorTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run() } catch { fatalError("Markdown editor: \(error)") }
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                app.postEvent(event, atStart: true)
            }
        }
        app.run()
    }

    static func run() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-markdown-editor-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("main.md")
        let source = "# Heading\n\n" + (0..<140).map { "Line \($0)\n\n" }.joined()
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = FileTab(path: path.path)
        let palette = EditorPalette.github(dark: false)
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        file.editorState.scrollY = 150
        let view = NativeMarkdownWysiwygView(file: file, palette: palette, font: font)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let text = view.textView!
        let scroll = view.scrollView!
        precondition(text.string == source)
        precondition(abs(scroll.contentView.bounds.origin.y - 150) < 2, "Expected restored scroll offset")
        var focusCount = 0
        view.configure(focused: true, font: font, onFocused: { focusCount += 1 })
        try await Task.sleep(for: .milliseconds(60))
        precondition(window.firstResponder === text && focusCount > 0)

        text.insertText("Edited ", replacementRange: NSRange(location: 2, length: 0))
        view.setVisible(false)
        precondition(file.isDirty && file.text.hasPrefix("# Edited Heading"))
        precondition(file.markdownEditorOwner == nil)
        file.save()
        let saved = try String(contentsOf: path, encoding: .utf8)
        precondition(saved == file.text)

        try "# From disk".write(to: path, atomically: true, encoding: .utf8)
        file.reloadFromDisk()
        try await Task.sleep(for: .milliseconds(60))
        precondition(text.string.hasPrefix("# Edited Heading"))
        view.setVisible(true)
        try await Task.sleep(for: .milliseconds(60))
        precondition(view.textView === text && text.string == "# From disk" && !file.isDirty)

        let second = NativeMarkdownWysiwygView(file: file, palette: palette, font: font)
        window.contentView = second
        second.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        precondition(file.markdownEditorOwner === second)
        text.insertText("Old ", replacementRange: NSRange(location: 2, length: 0))
        view.setVisible(false)
        precondition(file.markdownEditorOwner === second && file.text == "# From disk")
        second.setVisible(false)
        window.close()
        print("PASS: native Markdown engine, restored scroll, focus, immediate model edit, save, disk reload and ownership")
    }
}
