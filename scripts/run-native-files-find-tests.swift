import AppKit

@main
struct NativeFilesFindTest {
    static func check(_ assertion: @autoclosure () -> Bool, _ message: String) {
        if !assertion() { fatalError(message) }
    }

    static func settle(_ view: NSView, until condition: () -> Bool = { false }, limit: Double = 0.11) {
        let deadline = Date(timeIntervalSinceNow: limit)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            view.layoutSubtreeIfNeeded()
        } while !condition() && Date() < deadline
    }

    static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-search-\(UUID())")
        let first = directory.appendingPathComponent("first")
        let second = directory.appendingPathComponent("second")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let large = first.appendingPathComponent("many.txt")
        let replacementPath = second.appendingPathComponent("other.txt")
        let rows = 650
        try String(repeating: "汉字 🦊 needle suffix\n", count: rows).write(to: large, atomically: true, encoding: .utf8)
        try "top\n汉字 🦊 needle other\n".write(to: replacementPath, atomically: true, encoding: .utf8)
        let model = FilesFindModel()
        let view = NativeFilesFindView(model: model)
        view.configure(root: first.path)
        let win = NSWindow(contentRect: NSRect(x: 50, y: 70, width: 275, height: 450),
                           styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = view
        win.makeKeyAndOrderFront(nil)
        let ui = descendants(view)
        let search = ui.compactMap { $0 as? NSTextField }.first { $0.placeholderString == "Search" }!
        var focus: (Bool, Bool)?
        var opened: (String, Int, Int)?
        view.onInputFocusChanged = { focus = ($0, $1) }
        view.onOpenMatch = { opened = ($0, $1, $2) }
        settle(view)
        check(focus?.0 == true, "search did not receive focus")
        let editor = search.currentEditor() as? NSTextView ?? NSTextView()
        if search.currentEditor() != nil { editor.string = "needle" }
        else { search.stringValue = "needle" }
        _ = view.control(search, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        settle(view, until: { !model.isSearching }, limit: 3)
        settle(view)
        check(model.totalMatchCount == rows, "expected \(rows) UTF-8 matches, found \(model.totalMatchCount)")
        let table = ui.compactMap { $0 as? NSTableView }.first!
        check(table.numberOfRows == rows + 1, "flattened table row count failed")
        var cells = 0
        table.enumerateAvailableRowViews { _, _ in cells += 1 }
        check(cells > 0 && cells < 26, "native table mounted \(cells) rows")
        check(model.results.first?.matches.first?.column == 6, "UTF-16 column wrong")
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: win.windowNumber, context: nil, characters: "\r",
                                     charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        table.keyDown(with: enter)
        let openedFile = opened.map { URL(fileURLWithPath: $0.0).resolvingSymlinksInPath().path }
        check(openedFile == large.resolvingSymlinksInPath().path && opened?.1 == 1 && opened?.2 == 6,
              "open returned \(String(describing: opened)), expected \(large.path):1:6")
        let expand = ui.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Collapse / Expand All" }!
        expand.performClick(nil)
        settle(view)
        check(table.numberOfRows == 1, "collapse all did not remove match rows")
        expand.performClick(nil)
        settle(view)
        check(table.numberOfRows == rows + 1, "expand all did not restore rows")
        model.performSearch(rootPath: first.path)
        view.configure(root: second.path)
        settle(view, until: { !model.isSearching }, limit: 3)
        settle(view)
        let resolvedPaths = model.results.map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path }
        check(resolvedPaths == [replacementPath.resolvingSymlinksInPath().path], "old root published results into new search")
        model.isReplaceExpanded = true
        model.options.replaceText = "changed"
        settle(view)
        let replace = ui.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Replace All (⌥⌘Enter)" }!
        check(replace.isEnabled && !replace.isHidden, "replace all not enabled on completed result")
        replace.performClick(nil)
        settle(view, until: { !model.isSearching }, limit: 3)
        let saved = try String(contentsOf: replacementPath, encoding: .utf8)
        check(saved == "top\n汉字 🦊 changed other\n", "replace did not update actual file")
        let initialCRLF = "top\r\n汉字 🦊 needle previous\r\n"
        let changedCRLF = "top\r\n汉字 🦊 needle updated\r\n"
        try initialCRLF.write(to: replacementPath, atomically: true, encoding: .utf8)
        model.performSearch(rootPath: second.path)
        settle(view, until: { !model.isSearching }, limit: 3)
        check(model.totalMatchCount == 1, "CRLF search failed")
        try changedCRLF.write(to: replacementPath, atomically: true, encoding: .utf8)
        model.replaceAllInProject()
        let untouched = try String(contentsOf: replacementPath, encoding: .utf8)
        check(untouched == changedCRLF && model.statusMessage.contains("file changed"), "stale result modified an edited file")
        model.performSearch(rootPath: second.path)
        settle(view, until: { !model.isSearching }, limit: 3)
        model.replaceAllInProject()
        settle(view, until: { !model.isSearching }, limit: 3)
        let savedCRLF = try String(contentsOf: replacementPath, encoding: .utf8)
        check(savedCRLF == "top\r\n汉字 🦊 changed updated\r\n", "replacement rewrote line endings")
        model.performSearch(rootPath: first.path)
        model.clear()
        settle(view)
        check(model.results.isEmpty && table.numberOfRows == 0, "cleared query was repopulated")
        print("PASS: native Files search, \(rows) on-disk matches, \(cells) visible rows, focus, UTF-16 position, expand/collapse, project switch, CRLF preservation, rejection of stale replacement and clear")
        win.close()
    }
}
