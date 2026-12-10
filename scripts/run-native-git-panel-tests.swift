import AppKit

@main
struct NativeGitPanelTest {
    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    static func settle(_ view: NSView) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.10))
        view.layoutSubtreeIfNeeded()
    }
    static func require(_ value: @autoclosure () -> Bool, _ message: String) {
        if !value() { fatalError(message) }
    }
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-git-panel-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("one.txt")
        try "original".write(to: file, atomically: true, encoding: .utf8)
        let model = GitStatusModel()
        model.rootPath = folder.path
        model.repoRoot = folder.path
        model.repositoryIdentity = folder.path
        model.changedEntries = [.init(path: "one.txt", repositoryRoot: folder.path)]
        let view = NativeGitPanelView(model: model, project: nil, session: nil, openFile: { _ in }, openToSide: { _ in },
                                      openDiff: { _, _ in }, openCommitDiff: { _, _ in })
        let window = NSWindow(contentRect: NSRect(x: 80, y: 90, width: 280, height: 610),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        settle(view)
        let chrome = view.subviews.compactMap { $0 as? NativeGitPanelControls }.first!
        let list = view.subviews.compactMap { $0 as? NativeGitListView }.first!
        let table = list.documentView as! NSTableView
        let editor = views(chrome).compactMap { $0 as? GitCommitTextView }.first { $0.accessibilityLabel() == "Commit Message" }!
        require(view.window === window && table.numberOfRows == 2, "native Git panel did not show the change list")
        editor.string = "Draft from native editor"
        editor.delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: editor))
        settle(view)
        let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil, characters: "\r",
                                        charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        editor.keyDown(with: shortcut)
        settle(view)
        require(model.commits.count == 1 && model.commits[0].0 == "Draft from native editor", "command return did not route a commit")
        require(editor.string.isEmpty, "successful commit did not clear the draft")

        chrome.onAction(.filter)
        settle(view)
        chrome.onText(.filter("not present"))
        settle(view)
        require(table.numberOfRows == 1, "filter did not remove nonmatching changes")
        chrome.onAction(.filter)
        settle(view)
        require(table.numberOfRows == 2, "closing the filter did not restore rows")
        let branch = chrome.menuForAction(.branchMenu)!.items.first { $0.title == "other" }!
        _ = NSApp.sendAction(branch.action!, to: branch.target, from: branch)
        require(model.switchedBranches == ["other"], "native branch item did not route")
        model.branch = "external"
        settle(view)
        _ = NSApp.sendAction(branch.action!, to: branch.target, from: branch)
        require(model.switchedBranches == ["other"], "stale branch menu action was accepted")

        func requestDiscard() {
            let point = table.convert(NSPoint(x: 80, y: table.rect(ofRow: 1).midY), to: nil)
            let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                           clickCount: 1, pressure: 1)!
            let item = table.menu(for: event)!.items.first { $0.title == "Discard Changes…" }!
            _ = NSApp.sendAction(item.action!, to: item.target, from: item)
        }
        requestDiscard()
        require(window.attachedSheet != nil && model.confirmedDiscards.isEmpty, "discard should await AppKit confirmation")
        try "updated and longer".write(to: file, atomically: true, encoding: .utf8)
        window.endSheet(window.attachedSheet!, returnCode: .alertFirstButtonReturn)
        settle(view)
        require(model.rejectedDiscards == 1 && model.confirmedDiscards.isEmpty, "edited file did not invalidate discard")
        editor.string = "Old repository draft"
        editor.delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: editor))
        settle(view)
        model.repositoryIdentity = folder.path + "/switched"
        settle(view)
        require(editor.string.isEmpty, "repository switch did not clear the prior draft")
        requestDiscard()
        require(window.attachedSheet != nil, "expected second confirmation")
        window.contentView = NSView()
        settle(view)
        require(window.attachedSheet == nil && model.confirmedDiscards.isEmpty, "detaching panel did not cancel its sheet")
        print("PASS: native Git mount, commit shortcut, filter, stale branch menu and review-based discard cancellation")
        window.close()
    }
}
