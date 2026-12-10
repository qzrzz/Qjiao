import AppKit

/// 使用真实笔记模型、磁盘存储和编辑器；项目配置路径隔离在临时目录。
@main
struct AppKitNoteTests {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-note-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectConfigStore.root = root
        defer { try? FileManager.default.removeItem(at: root) }
        let first = UUID()
        let second = UUID()
        NoteStore.save("First project", for: first)
        NoteStore.save("Second project", for: second)
        let model = NoteModel()
        model.bind(to: first)
        let view = NoteEditorView()
        view.configure(model: model, hasProject: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 220), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let scroll = view.subviews.compactMap { $0 as? NSScrollView }.first!
        let editor = scroll.documentView as! NSTextView
        let identity = ObjectIdentifier(editor)
        precondition(editor.string == "First project" && editor.isEditable)
        precondition(!String(reflecting: type(of: editor)).hasPrefix("SwiftUI."))
        precondition(editor.usesFindBar && !editor.isRichText)
        editor.string = "Edited first"
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        try await Task.sleep(for: .milliseconds(30))
        precondition(model.text == "Edited first" && editor.selectedRange().location == 6)
        model.bind(to: second)
        // 切项目到原生视图刷新之间的旧编辑事件必须被丢弃。
        editor.string = "Late edit from previous project"
        view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        precondition(model.text == "Second project")
        view.configure(model: model, hasProject: true)
        precondition(NoteStore.load(for: first) == "Edited first")
        precondition(editor.string == "Second project" && editor.selectedRange().location == 0)
        precondition(ObjectIdentifier(scroll.documentView!) == identity)
        precondition(editor.undoManager?.canUndo == false)

        // 项目切换不能把输入法的组合内容与旧撤销记录带到下一项目。
        editor.setMarkedText("拼音组合", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: 0, length: 0))
        model.bind(to: first)
        view.configure(model: model, hasProject: true)
        precondition(!editor.hasMarkedText() && editor.string == "Edited first")
        precondition(model.text == "Edited first")
        precondition(NoteStore.load(for: first) == "Edited first")

        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        model.updateText("x")
        try await Task.sleep(for: .milliseconds(30))
        precondition(editor.string == "x" && editor.selectedRange().location <= 1)
        model.updateText("Final unsaved edit")
        let command = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45)!
        window.makeFirstResponder(editor)
        precondition(editor.performKeyEquivalent(with: command))
        window.makeFirstResponder(nil)
        precondition(!editor.performKeyEquivalent(with: command))
        view.flushAndStop()
        precondition(NoteStore.load(for: first) == "Final unsaved edit")
        window.makeFirstResponder(editor)
        model.bind(to: nil)
        view.configure(model: model, hasProject: false)
        precondition(!editor.isEditable && scroll.isHidden)
        precondition(window.firstResponder !== editor)
        precondition(!editor.performKeyEquivalent(with: command))
        window.orderOut(nil)
        print("PASS: native note identity/caret, project-isolated persistence/undo/IME, shorter text selection, final flush, focus-aware shortcut isolation, empty state")
    }
}
