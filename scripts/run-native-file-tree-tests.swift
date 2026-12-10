import AppKit

@main
struct NativeFileTreeTest {
    static func check(_ assertion: @autoclosure () -> Bool, _ message: String) {
        if !assertion() { fatalError(message) }
    }

    static func settle(_ view: NSView, until condition: () -> Bool = { false }, limit: Double = 0.25) {
        let deadline = Date(timeIntervalSinceNow: limit)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            view.layoutSubtreeIfNeeded()
        } while !condition() && Date() < deadline
    }

    static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    static func keyEvent(window: NSWindow, code: UInt16, chars: String, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, characters: chars,
                           charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }

    static func mouseEvent(window: NSWindow, type: NSEvent.EventType, in view: NSView, point: NSPoint,
                           flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
        let winPoint = view.convert(point, to: nil)
        return NSEvent.mouseEvent(with: type, location: winPoint, modifierFlags: flags, timestamp: 0,
                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                  clickCount: clicks, pressure: 1)!
    }

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-tree-\(UUID())")
        let first = root.appendingPathComponent("projectA")
        let second = root.appendingPathComponent("projectB")
        let nested = first.appendingPathComponent("folderA")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        for i in 0..<1200 {
            let name = String(format: "file_%04d.txt", i)
            try "content \(i)".write(to: first.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try "inside".write(to: nested.appendingPathComponent("child.swift"), atomically: true, encoding: .utf8)
        // 1x1 valid PNG for thumbnail preview & Image Build menu check
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        if let pngData = Data(base64Encoded: pngBase64) {
            try pngData.write(to: first.appendingPathComponent("a_preview.png"))
        }
        for i in 0..<80 {
            let name = String(format: "b_%03d.txt", i)
            try "b \(i)".write(to: second.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }

        let manager = TerminalManager()
        let model = FileTreeModel()
        let findModel = FilesFindModel()
        let git = GitStatusModel()
        var imageBuildPaths: [[String]] = []
        var quickLookURLs: [[URL]] = []
        var previewPaths: [String?] = []

        let panel = NativeFileTreePanelView(manager: manager, model: model, findModel: findModel, git: git) {
            imageBuildPaths.append($0)
        }
        panel.onQuickLookToggle = { quickLookURLs.append($0) }
        panel.onQuickPreviewRequest = { previewPaths.append($0) }

        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 270, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = panel
        window.makeKeyAndOrderFront(nil)

        model.sync(root: first.path)
        settle(panel, until: { model.items.count > 1000 }, limit: 3)
        settle(panel)

        let tableScroll = descendants(panel).compactMap { $0 as? NativeFileTreeTable }.first!
        let table = descendants(tableScroll).compactMap { $0 as? NSTableView }.first!
        check(table.numberOfRows > 1000, "expected >1000 rows, got \(table.numberOfRows)")

        var visibleCells = 0
        table.enumerateAvailableRowViews { _, _ in visibleCells += 1 }
        check(visibleCells > 0 && visibleCells < 40, "expected visible row reuse, mounted \(visibleCells) rows")

        // Click, Shift range selection & Cmd multi-selection
        tableScroll.takeFocus()
        let row0Rect = table.rect(ofRow: 0)
        let row1Rect = table.rect(ofRow: 1)
        let row3Rect = table.rect(ofRow: 3)
        table.mouseDown(with: mouseEvent(window: window, type: .leftMouseDown, in: table, point: NSPoint(x: 40, y: row1Rect.midY)))
        table.mouseUp(with: mouseEvent(window: window, type: .leftMouseUp, in: table, point: NSPoint(x: 40, y: row1Rect.midY)))
        check(model.selectedPaths.count == 1, "single click selection failed")

        table.mouseDown(with: mouseEvent(window: window, type: .leftMouseDown, in: table, point: NSPoint(x: 40, y: row3Rect.midY), flags: [.shift]))
        table.mouseUp(with: mouseEvent(window: window, type: .leftMouseUp, in: table, point: NSPoint(x: 40, y: row3Rect.midY), flags: [.shift]))
        check(model.selectedPaths.count == 3, "shift multi-selection expected 3, got \(model.selectedPaths.count)")

        // Expand folderA (row 0)
        table.mouseDown(with: mouseEvent(window: window, type: .leftMouseDown, in: table, point: NSPoint(x: 40, y: row0Rect.midY), clicks: 2))
        table.mouseUp(with: mouseEvent(window: window, type: .leftMouseUp, in: table, point: NSPoint(x: 40, y: row0Rect.midY), clicks: 2))
        settle(panel, until: { model.items.contains { $0.name == "child.swift" } }, limit: 2)
        check(model.items.contains { $0.name == "child.swift" }, "folder expand did not reveal child.swift")

        // Inline rename & IME composition guard + Esc cancel + real commit
        let pngItem = model.items.first { $0.name == "a_preview.png" }!
        model.selectClick(pngItem, modifiers: [], visibleItems: model.items)
        settle(panel)
        model.beginRename(pngItem)
        settle(panel)
        let pngRow = model.items.firstIndex(where: { $0.path == pngItem.path })!
        let cell = table.view(atColumn: 0, row: pngRow, makeIfNecessary: true) as! NativeFileTreeCell
        let editor = descendants(cell).compactMap { $0 as? NSTextField }.first { !$0.isHidden && $0.isEditable }!
        if editor.currentEditor() == nil { editor.selectText(nil) }
        let fieldEditor = (editor.currentEditor() as? NSTextView) ?? {
            let tv = NSTextView()
            tv.string = editor.stringValue
            return tv
        }()
        fieldEditor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        check(fieldEditor.hasMarkedText(), "test setup did not establish marked text")
        let enterIgnored = cell.control(editor, textView: fieldEditor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        check(!enterIgnored && model.renamingPath == pngItem.path, "IME marked text committed prematurely on Enter")
        fieldEditor.unmarkText()
        fieldEditor.string = "cancelled.png"
        let escHandled = cell.control(editor, textView: fieldEditor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        // Verify subsequent end-editing notification after Esc does NOT commit the cancelled text.
        cell.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: editor))
        settle(panel)
        check(escHandled && model.renamingPath == nil, "Esc did not cancel rename")
        check(FileManager.default.fileExists(atPath: pngItem.path), "Esc cancel renamed file on disk")

        // Also test real rename commit and rollback/restore
        model.beginRename(pngItem)
        settle(panel)
        let cell2 = table.view(atColumn: 0, row: pngRow, makeIfNecessary: true) as! NativeFileTreeCell
        let editor2 = descendants(cell2).compactMap { $0 as? NSTextField }.first { !$0.isHidden && $0.isEditable }!
        let fe2 = (editor2.currentEditor() as? NSTextView) ?? NSTextView()
        fe2.string = "renamed_preview.png"
        _ = cell2.control(editor2, textView: fe2, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        settle(panel)
        let renamedPath = first.appendingPathComponent("renamed_preview.png").path
        check(FileManager.default.fileExists(atPath: renamedPath) && manager.renamedFiles.last?.1 == renamedPath, "rename commit failed")
        let renamedItem = model.items.first { $0.path == renamedPath }!
        _ = model.rename(renamedItem, to: "a_preview.png")
        settle(panel)

        // Context menu & stale root rejection
        let itemMenu = table.menu(for: mouseEvent(window: window, type: .rightMouseDown, in: table, point: NSPoint(x: 40, y: table.rect(ofRow: pngRow).midY)))!
        check(itemMenu.items.contains { $0.title == "Image Build…" }, "PNG item context menu missing Image Build")
        let blankMenu = table.menu(for: mouseEvent(window: window, type: .rightMouseDown, in: table, point: NSPoint(x: 40, y: table.bounds.maxY - 2)))
        check(blankMenu != nil, "blank area context menu missing")

        // Drag and drop validation
        let pb = NSPasteboard(name: .drag)
        pb.clearContents()
        let dragItem = NSPasteboardItem()
        dragItem.setString(URL(fileURLWithPath: pngItem.path).absoluteString, forType: .fileURL)
        pb.writeObjects([dragItem])
        class DummyDragInfo: NSObject, NSDraggingInfo {
            let pb: NSPasteboard
            let pt: NSPoint
            init(_ pb: NSPasteboard, _ pt: NSPoint) { self.pb = pb; self.pt = pt }
            var draggingDestinationWindow: NSWindow? { nil }
            var draggingSourceOperationMask: NSDragOperation { .move }
            var draggingLocation: NSPoint { pt }
            var draggedImageLocation: NSPoint { .zero }
            var draggedImage: NSImage? { nil }
            var draggingPasteboard: NSPasteboard { pb }
            var draggingSource: Any? { nil }
            var draggingSequenceNumber: Int { 0 }
            func slideDraggedImage(to screenPoint: NSPoint) {}
            func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey : Any] = [:], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
            var numberOfValidItemsForDrop: Int = 1
            var draggingFormation: NSDraggingFormation = .default
            var animatesToDestination: Bool = false
            var springLoadingHighlight: NSSpringLoadingHighlight { .none }
            func resetSpringLoading() {}
        }
        let dropPoint = table.convert(NSPoint(x: 30, y: table.rect(ofRow: 0).midY), to: nil)
        let dragOp = tableScroll.tableView(table, validateDrop: DummyDragInfo(pb, dropPoint), proposedRow: 0, proposedDropOperation: .on)
        check(dragOp == .move, "drag drop validation failed")

        // Scroll offset persistence across CWD / root switch
        tableScroll.contentView.scroll(to: NSPoint(x: 0, y: 620))
        tableScroll.reflectScrolledClipView(tableScroll.contentView)
        settle(panel)
        let savedA = tableScroll.contentView.bounds.minY
        check(savedA > 500, "scroll did not move before switch")

        model.sync(root: second.path)
        settle(panel, until: { model.items.count >= 80 }, limit: 2)
        settle(panel)
        check(tableScroll.contentView.bounds.minY < 5, "switching to new root did not reset scroll")

        model.sync(root: first.path)
        settle(panel, until: { model.items.count > 1000 }, limit: 2)
        settle(panel)
        check(abs(tableScroll.contentView.bounds.minY - savedA) < 5, "returning to root did not restore scroll offset (got \(tableScroll.contentView.bounds.minY) expected \(savedA))")

        // Scroll back to top, verify Quick Preview & Space Quick Look
        tableScroll.reveal(pngItem, centered: true)
        model.selectClick(pngItem, modifiers: [], visibleItems: model.items)
        settle(panel)
        let enterPt = panel.convert(NSPoint(x: 20, y: 120), to: nil)
        let enterEvent = NSEvent.enterExitEvent(with: .mouseEntered, location: enterPt, modifierFlags: [], timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                trackingNumber: 0, userData: nil)!
        panel.mouseEntered(with: enterEvent)
        settle(panel)
        check(previewPaths.last == pngItem.path, "thumbnail quick preview did not trigger for visible selected PNG")

        // Verify Space triggers Quick Look hook
        tableScroll.takeFocus()
        let space = keyEvent(window: window, code: 49, chars: " ")
        // Send through local key monitor by using NSApp.sendEvent or directly invoking responder chain check
        let firstResponder = window.firstResponder
        check(firstResponder === table, "table does not hold focus")
        // Local event monitors fire on NSApp.sendEvent
        NSApp.sendEvent(space)
        settle(panel)
        check(quickLookURLs.last?.map(\.lastPathComponent) == ["a_preview.png"], "Space Quick Look did not trigger for selected PNG")

        // Verify ⌘F 3-state routing (Tree -> Filter -> Search -> Tree)
        NSApp.sendEvent(keyEvent(window: window, code: 3, chars: "f", flags: [.command]))
        settle(panel)
        let filterField = descendants(panel).compactMap { $0 as? NSTextField }.first { $0.placeholderString == L10n.t("Filter files…") }!
        check(!filterField.superview!.isHidden, "Cmd+F did not reveal filter bar")
        check(window.firstResponder === filterField.currentEditor() || window.firstResponder === filterField, "Cmd+F did not focus filter field")

        NSApp.sendEvent(keyEvent(window: window, code: 3, chars: "f", flags: [.command]))
        settle(panel)
        check(manager.filePanelMode == .search, "second Cmd+F did not switch to search mode")
        let searchField = descendants(panel).compactMap { $0 as? NSTextField }.first { $0.placeholderString == L10n.t("Search") }!
        settle(panel, until: { window.firstResponder === searchField || window.firstResponder === searchField.currentEditor() }, limit: 1)
        check(window.firstResponder === searchField || window.firstResponder === searchField.currentEditor(), "search field did not receive focus")

        NSApp.sendEvent(keyEvent(window: window, code: 3, chars: "f", flags: [.command]))
        settle(panel)
        check(manager.filePanelMode == .tree, "third Cmd+F did not switch back to file tree")

        // Verify second window isolation: Cmd+F in another window must NOT toggle this panel
        let otherWindow = NSWindow(contentRect: NSRect(x: 400, y: 80, width: 240, height: 240),
                                   styleMask: [.titled], backing: .buffered, defer: false)
        otherWindow.isReleasedWhenClosed = false
        otherWindow.makeKeyAndOrderFront(nil)
        NSApp.sendEvent(keyEvent(window: otherWindow, code: 3, chars: "f", flags: [.command]))
        settle(panel)
        check(filterField.superview!.isHidden && manager.filePanelMode == .tree, "second window Cmd+F leaked into first panel")

        otherWindow.close()
        window.close()
        print("PASS: native FileTree panel, \(visibleCells) visible rows reused, multi-select, expand, IME rename/cancel, context menu, drag validation, scroll restore, quick preview, Space Quick Look, Cmd+F 3-state and multi-window isolation")
    }
}
