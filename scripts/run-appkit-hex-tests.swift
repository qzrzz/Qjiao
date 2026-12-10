import AppKit

/// 需要 WindowServer；模型的字节 / 搜索 / 撤销另有无窗口测试。
@main
struct AppKitHexTests {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await runTests() } catch { fatalError("Hex UI regression failed: \(error)") }
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { app.postEvent(event, atStart: true) }
        }
        app.run()
    }
    @MainActor
    static func runTests() async throws {
        L10n.shared.setLanguage(.english)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-hex-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fixture.bin")
        try Data((0..<4096).map { UInt8(truncatingIfNeeded: $0) }).write(to: path)
        let file = FileTab(path: path.path, hexEditor: true)
        file.editorState = .init(selectionLocation: 17, selectionLength: 2, scrollX: 0, scrollY: 200)
        let root = HexFilePaneView(file: file)
        root.update(isFocused: true, hasMultiplePanes: false, actions: .init())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 450), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.setContentSize(NSSize(width: 800, height: 450))
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(100))
        root.layoutSubtreeIfNeeded()
        precondition(file.editorView === root.host.scroll && file.hexEditorOwner === root.host.editor)
        precondition(file.hexFindOwner === root.toolbar)
        precondition(root.host.editor.selectedRange == NSRange(location: 17, length: 2))
        precondition(abs(root.host.scroll.contentView.bounds.origin.y - 200) < 1)
        let editor = root.host.editor
        file.onHexFindAction?(.show)
        precondition(window.firstResponder === root.toolbar.findInput.editor)
        root.toolbar.findInput.editor.insertText("AB", replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(100))
        precondition(file.hexFindQuery == "AB" && file.hexMatches.count == 16)
        precondition(root.host.editor === editor)
        func key(_ character: String, flags: NSEvent.ModifierFlags, code: UInt16) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
        }
        precondition(root.toolbar.findInput.editor.performKeyEquivalent(with: key("g", flags: [.command], code: 5)))
        precondition(file.hexCurrentMatchIndex == 1)
        precondition(root.toolbar.findInput.editor.performKeyEquivalent(with: key("g", flags: [.command, .shift], code: 5)))
        precondition(file.hexCurrentMatchIndex == 0)
        precondition(root.toolbar.findInput.editor.performKeyEquivalent(with: key("f", flags: [.command, .option], code: 3)))
        root.layoutSubtreeIfNeeded()
        precondition(root.toolbar.isReplaceExpanded && window.firstResponder === root.toolbar.replaceInput.editor)
        precondition(root.host.frame.minY == 64)
        root.toolbar.replaceInput.editor.insertText("CD", replacementRange: NSRange(location: 0, length: 0))
        precondition(file.hexReplaceQuery == "CD")
        root.toolbar.setReplaceExpanded(false)
        precondition(window.firstResponder === root.toolbar.findInput.editor)
        let find = root.toolbar.findInput.editor
        find.setMarkedText("中", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 2))
        precondition(file.hexFindQuery == "AB")
        find.unmarkText()
        precondition(file.hexFindQuery == "中")
        _ = root.toolbar.findInput.textView(find, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        try await Task.sleep(for: .milliseconds(20))
        precondition(window.firstResponder === editor)
        file.onHexFindAction?(.show)
        precondition(root.toolbar.findInput.editor.performKeyEquivalent(with: key("e", flags: [.command], code: 14)))
        precondition(file.hexFindMode == .hex && file.hexFindQuery == "41 42")
        window.setContentSize(NSSize(width: 180, height: 450))
        root.layoutSubtreeIfNeeded()
        root.toolbar.layoutSubtreeIfNeeded()
        for child in root.toolbar.subviews where !child.isHidden { precondition(child.frame.maxX <= root.toolbar.bounds.width + 1) }
        let overflow = root.toolbar.makeOverflowMenu(replacement: false)
        precondition(overflow.items.contains { $0.title == L10n.t("Hex Search") })
        precondition(overflow.items.contains { $0.title == L10n.t("Show Replace") })
        // 新宿主接管之后，旧宿主卸载不能清除新菜单回调，也不能写回旧输入。
        let successor = HexEditorToolbar(file: file)
        successor.setActive(true)
        root.toolbar.setActive(false)
        precondition(file.hexFindOwner === successor && file.onHexFindAction != nil)
        let query = file.hexFindQuery
        root.toolbar.findInput.onChange("late old input")
        precondition(file.hexFindQuery == query)
        successor.setActive(false)
        root.setVisible(false)
        precondition(file.hexFindOwner == nil && file.hexEditorOwner == nil)
        root.setVisible(true)
        precondition(file.hexFindOwner === root.toolbar)
        // 直接路由原生十六进制文件，不创建旧文件宿主。
        let routed = FilePaneSurface(file: file)
        precondition(routed.subviews.first is HexFilePaneView)
        routed.setVisible(false)
        window.setContentSize(NSSize(width: 800, height: 450))
        window.appearance = NSAppearance(named: .aqua)
        file.hexFindMode = .hex
        file.hexFindQuery = "41 ??"
        file.hexReplaceMode = .hex
        file.hexReplaceQuery = "42 43"
        root.toolbar.setReplaceExpanded(true)
        try await Task.sleep(for: .milliseconds(100))
        root.layoutSubtreeIfNeeded()
        root.displayIfNeeded()
        if let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) { try png.write(to: URL(fileURLWithPath: "/tmp/qjiao-hex-pane.png")) }
        }
        L10n.shared.setLanguage(.japanese)
        window.setContentSize(NSSize(width: 320, height: 450))
        try await Task.sleep(for: .milliseconds(100))
        root.layoutSubtreeIfNeeded()
        root.toolbar.layoutSubtreeIfNeeded()
        let mode = root.toolbar.subviews.compactMap { $0 as? NSSegmentedControl }.first!
        precondition(mode.label(forSegment: 0) == L10n.t("TEXT"))
        for child in root.toolbar.subviews where !child.isHidden { precondition(child.frame.maxX <= root.toolbar.bounds.width + 1) }
        // 读取失败直接进入原生占位页；语言变化与普通模型更新保持同一实例。
        let missingFile = FileTab(path: directory.appendingPathComponent("missing.bin").path)
        let missingSurface = FilePaneSurface(file: missingFile)
        let placeholder = missingSurface.subviews.first as! UnavailableFilePaneView
        placeholder.frame = NSRect(x: 0, y: 0, width: 180, height: 120)
        placeholder.layoutSubtreeIfNeeded()
        let label = placeholder.subviews.compactMap { $0 as? NSTextField }.first!
        precondition(label.stringValue == L10n.t("Could not read file"))
        L10n.shared.setLanguage(.chineseSimplified)
        try await Task.sleep(for: .milliseconds(20))
        precondition(label.stringValue == "无法读取文件")
        missingFile.saveError = "fixture"
        try await Task.sleep(for: .milliseconds(20))
        precondition(missingSurface.subviews.first === placeholder)
        var focusedPlaceholder = false
        var placeholderActions = PaneContentActions()
        placeholderActions.onFocused = { focusedPlaceholder = true }
        placeholder.update(isFocused: false, hasMultiplePanes: true, actions: placeholderActions)
        placeholder.mouseDown(with: key("", flags: [], code: 0))
        precondition(focusedPlaceholder)
        let textURL = directory.appendingPathComponent("ordinary.txt")
        try "plain text".write(to: textURL, atomically: true, encoding: .utf8)
        let textFile = FileTab(path: textURL.path)
        let textSurface = FilePaneSurface(file: textFile)
        precondition(textSurface.subviews.first is TextFilePaneView)
        window.close()
        print("PASS: native hex host/scroll identity, restoration, find/replace focus, IME, compact menu, callback handoff and native hex/unavailable routing with localization")
    }
}
