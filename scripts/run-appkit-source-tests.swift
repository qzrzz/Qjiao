import AppKit
import STTextView

/// 生产 STTextView、文件模型与原生 pane；语法高亮、终端运行及主题后端用明确的替身隔离。
@main
struct AppKitSourceTests {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await runTests() } catch { fatalError("Source UI regression failed: \(error)") }
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { app.postEvent(event, atStart: true) }
        }
        app.run()
    }
    @MainActor
    static func runTests() async throws {
        L10n.shared.setLanguage(.english)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao source \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fixture.js")
        let original = (0..<600).map { "const value\($0) = '\(String(repeating: "abc", count: 30))';" }.joined(separator: "\n")
        try original.write(to: path, atomically: true, encoding: .utf8)
        let bin = directory.appendingPathComponent("node_modules/.bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let tool = bin.appendingPathComponent("oxfmt")
        try "#!/bin/sh\nprintf '%s' 'formatted source' > \"$1\"\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let file = FileTab(path: path.path)
        file.editorState = .init(selectionLocation: 20, selectionLength: 3, scrollX: 0, scrollY: 200)
        let routed = FilePaneSurface(file: file)
        let root = routed.subviews.first as! TextFilePaneView
        var focusCount = 0
        var actions = PaneContentActions()
        actions.onFocused = { focusCount += 1 }
        routed.update(isFocused: true, hasMultiplePanes: false, actions: actions)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 450), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = routed
        window.setContentSize(NSSize(width: 800, height: 450))
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(200))
        routed.layoutSubtreeIfNeeded()
        let editor = root.host.textView
        let scroll = root.host.scrollView
        precondition(file.editorView === scroll && file.textView === editor && file.textEditorOwner != nil)
        precondition(editor.text == original && editor.textSelection == NSRange(location: 20, length: 3))
        precondition(abs(scroll.contentView.bounds.minY - 200) < 2, "Saved source scroll offset must survive initial layout: \(scroll.contentView.bounds.minY)")
        precondition(root.status.formatters.first?.id == "oxfmt")
        // 编辑与撤销都使用实际 STTextView，状态变化保持宿主和文档视图身份。
        editor.insertText("hello", replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(30))
        precondition(file.text.hasPrefix("hello") && file.isDirty)
        precondition(root.host.textView === editor && root.host.scrollView === scroll)
        precondition(editor.undoManager?.canUndo == true)
        editor.undoManager?.undo()
        precondition(file.text == original && !file.isDirty)
        editor.undoManager?.redo()
        precondition(file.text.hasPrefix("hello") && file.isDirty)
        editor.textSelection = NSRange(location: 0, length: 5)
        precondition(file.editorState.selectionLocation == 0 && file.editorState.selectionLength == 5)
        precondition(file.selectionSummary != nil)
        file.onJumpToSelection?(NSRange(location: 9999999, length: 99))
        try await Task.sleep(for: .milliseconds(20))
        precondition(editor.textSelection.location == file.text.utf16.count && editor.textSelection.length == 0)
        let saveMenu = NativeFileSaveMenu.make(file: file)
        precondition(saveMenu.items.first?.isEnabled == true)
        saveMenu.performActionForItem(at: 0)
        let saved = try String(contentsOf: path, encoding: .utf8)
        precondition(!file.isDirty && saved == file.text)
        // 系统查找条仍由 STTextView / NSScrollView 承载，不创建新的编辑器。
        file.performFindAction(.show)
        precondition(scroll.isFindBarVisible)
        file.performFindAction(.hide)
        precondition(!scroll.isFindBarVisible)
        let wasWrap = AppSettings.shared.wrapLines
        root.status.wrap.onInvoke()
        precondition(AppSettings.shared.wrapLines != wasWrap && editor.isHorizontallyResizable == wasWrap)
        precondition(root.host.textView === editor)
        root.status.run.onInvoke()
        precondition(ScriptRunner.shared.runPaths == [path.path])
        root.status.run.onInvoke()
        precondition(ScriptRunner.shared.stoppedPaths == [path.path])
        // 外部重载截断选区，并清除针对旧文档的撤销记录。
        try "short".write(to: path, atomically: true, encoding: .utf8)
        file.reloadFromDisk()
        precondition(editor.text == "short" && editor.textSelection.location <= 5 && editor.undoManager?.canUndo == false)
        precondition(root.host.textView === editor)
        // 格式化快捷键在编辑器焦点范围内运行，执行真实临时脚本。
        window.makeFirstResponder(editor)
        let formatKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "p", charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35)!
        precondition(editor.performKeyEquivalent(with: formatKey))
        for _ in 0..<100 where root.status.formattingID != nil { try await Task.sleep(for: .milliseconds(20)) }
        precondition(root.status.formattingID == nil && root.status.formatterError == nil)
        precondition(file.text == "formatted source" && editor.text == "formatted source")
        // 格式化期间输入不能被晚到的完成回调覆盖。
        try "#!/bin/sh\n/bin/sleep 0.15\nprintf '%s' 'disk formatted' > \"$1\"\n".write(to: tool, atomically: true, encoding: .utf8)
        root.status.formatFirst()
        editor.insertText("local ", replacementRange: NSRange(location: 0, length: 0))
        for _ in 0..<100 where root.status.formattingID != nil { try await Task.sleep(for: .milliseconds(20)) }
        precondition(file.text.hasPrefix("local ") && file.isDirty && file.hasExternalConflict)
        precondition(editor.text == file.text)
        file.resolveConflictWithReload()
        precondition(file.text == "disk formatted" && editor.text == "disk formatted")
        // 组合输入在隐藏时提交一次，不能被 unmarkText 删除或重复写入。
        window.makeFirstResponder(editor)
        editor.textSelection = NSRange(location: 0, length: 0)
        editor.setMarkedText("中文", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 0))
        precondition(editor.hasMarkedText())
        routed.setVisible(false)
        precondition(!editor.hasMarkedText() && file.text == "中文disk formatted")
        routed.setVisible(true)
        try await Task.sleep(for: .milliseconds(20))
        window.setContentSize(NSSize(width: 180, height: 300))
        routed.layoutSubtreeIfNeeded()
        root.status.layoutSubtreeIfNeeded()
        for child in root.status.subviews where !child.isHidden { precondition(child.frame.maxX <= root.status.bounds.width + 1) }
        let menu = root.status.makeOverflowMenu()
        precondition(menu.items.contains { $0.title == L10n.t("Toggle line wrapping") })
        precondition(menu.items.contains { $0.title.contains("oxc") })
        // 隐藏后不再响应旧底栏动作，恢复仍使用原来的编辑器。
        routed.setVisible(false)
        let wrapBeforeHiddenClick = AppSettings.shared.wrapLines
        root.status.wrap.onInvoke()
        precondition(AppSettings.shared.wrapLines == wrapBeforeHiddenClick && file.textEditorOwner == nil)
        routed.setVisible(true)
        try await Task.sleep(for: .milliseconds(20))
        precondition(file.editorView === scroll && root.host.textView === editor)
        // 新宿主先接管，旧宿主的卸载和文本事件均不能影响新回调。
        let successor = SourceEditorHostView(file: file, font: TerminalFont.current(), palette: .github(dark: false), syntaxTheme: SyntaxHighlighting.theme(themeName: "", dark: false), wrapLines: true)
        successor.setFocused(true)
        window.contentView = successor
        try await Task.sleep(for: .milliseconds(30))
        precondition(file.editorView === successor.scrollView)
        let beforeLateEvent = file.text
        root.host.setVisible(false)
        editor.insertText("late", replacementRange: NSRange(location: 0, length: 0))
        precondition(file.text == beforeLateEvent && file.editorView === successor.scrollView && file.onReloadEditorText != nil)
        successor.setVisible(false)
        precondition(file.textEditorOwner == nil && file.onReloadEditorText == nil && file.editorView == nil)
        precondition(!successor.textView.performKeyEquivalent(with: formatKey), "A host without a native formatter must let the legacy shortcut propagate")
        window.contentView = routed
        routed.setVisible(true)
        window.setContentSize(NSSize(width: 800, height: 450))
        try await Task.sleep(for: .milliseconds(30))
        routed.layoutSubtreeIfNeeded()
        routed.displayIfNeeded()
        if let bitmap = routed.bitmapImageRepForCachingDisplay(in: routed.bounds) {
            routed.cacheDisplay(in: routed.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) { try png.write(to: URL(fileURLWithPath: "/tmp/qjiao-source-pane.png")) }
        }
        // 菜单打开后重命名仍复用源码宿主；旧格式化动作不能落到新路径。
        let renamed = directory.appendingPathComponent("renamed.txt")
        try FileManager.default.moveItem(at: path, to: renamed)
        file.updatePath(renamed.path)
        try await Task.sleep(for: .milliseconds(50))
        precondition(routed.subviews.first === root && root.host.textView === editor)
        menu.performActionForItem(at: menu.items.count - 1)
        precondition(root.status.formattingID == nil && file.path == renamed.path)
        precondition(focusCount > 0)
        window.close()
        print("PASS: native source routing, real STTextView edit/undo/find, scroll/selection, reload, wrap/run, formatter completion/race, compact actions, IME commit, stale menus and host handoff")
    }
}
