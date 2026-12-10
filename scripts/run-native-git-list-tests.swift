import AppKit

@main
struct NativeGitListTest {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError(message) }
    }
    static func settle(_ view: NSView) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
        view.layoutSubtreeIfNeeded()
    }
    static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        let view = NativeGitListView()
        let window = NSWindow(contentRect: NSRect(x: 100, y: 90, width: 270, height: 510),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        let table = view.documentView as! NSTableView
        let context = GitListContext(root: "/one", branch: "main", head: "old")
        let staged = GitListRow.Action(command: .unstage, symbol: "minus", title: "Unstage Changes")
        let discard = GitListRow.Action(command: .discard, symbol: "arrow.uturn.backward", title: "Discard Changes")
        let changeCount = 4_000
        let all = (0..<changeCount).map {
            GitListRow.change(.init(entry: .init(path: "src/file\($0).swift"), kind: .unstaged,
                                    status: "M", disabled: false, checked: false, action: discard, canInsertInTerminal: true))
        }
        let samePathStaged = GitListRow.change(.init(entry: .init(path: "src/file0.swift", staged: "M"), kind: .staged,
                                                     status: "M", disabled: false, checked: false, action: staged,
                                                     canInsertInTerminal: false))
        let header = GitListRow.section(.init(group: .changes, title: "CHANGES", count: changeCount, collapsed: false))
        var opened: [String] = []
        var requestedPages = 0
        var calls: [(String, GitListCommand)] = []
        view.onCommand = { row, command in
            calls.append((row.id, command))
            if command == .open { opened.append(row.id) }
            if command == .loadMore { requestedPages += 1 }
        }
        let rows = [header, samePathStaged] + all
        view.display(rows, context: context)
        settle(view)
        require(table.numberOfRows == changeCount + 2, "partial rows lost")
        var visibleCount = 0
        table.enumerateAvailableRowViews { _, _ in visibleCount += 1 }
        require(visibleCount > 0 && visibleCount < 25, "native list materialized \(visibleCount) rows")
        require(rows[1].id != rows[2].id, "staged and unstaged row identity collided")
        let popupPoint = table.convert(NSPoint(x: 80, y: table.rect(ofRow: 2).midY), to: nil)
        let menuEvent = NSEvent.mouseEvent(with: .rightMouseDown, location: popupPoint, modifierFlags: [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                          clickCount: 1, pressure: 1)!
        let menu = table.menu(for: menuEvent)!
        let stage = menu.items.first { $0.title == "Stage Changes" }!
        _ = NSApp.sendAction(stage.action!, to: stage.target, from: stage)
        require(calls.last?.0 == rows[2].id && calls.last?.1 == .stage, "menu had wrong target")

        view.contentView.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: 700).minY + 4))
        view.reflectScrolledClipView(view.contentView)
        settle(view)
        let oldRow = table.rows(in: table.visibleRect).location
        let existingView = table.view(atColumn: 0, row: oldRow, makeIfNecessary: false)!
        let changedHeader = GitListRow.section(.init(group: .changes, title: "CHANGES", count: changeCount + 1, collapsed: false))
        view.display([changedHeader] + rows.dropFirst(), context: context)
        require(table.view(atColumn: 0, row: oldRow, makeIfNecessary: false) === existingView, "same-order change remounted visible cell")
        let inserted = GitListRow.notice(id: "new", title: "Refreshing repository…", symbol: "ellipsis")
        view.display([inserted] + rows, context: context)
        settle(view)
        require(table.rows(in: table.visibleRect).location == oldRow + 1, "insertion shifted visible anchor")

        view.display(rows, context: .init(root: "/two", branch: "main", head: "new"))
        settle(view)
        let oldCalls = calls.count
        _ = NSApp.sendAction(stage.action!, to: stage.target, from: stage)
        require(calls.count == oldCalls, "old context menu crossed repository identity")
        require(table.visibleRect.minY == 0, "new repository did not reset scroll")

        let file = GitStatusModel.RecentCommit.FileChange(status: "M", path: "src/code.swift")
        let commit = GitStatusModel.RecentCommit(hash: "oid", shortHash: "oid", subject: "Test history", author: "Qiao",
                                                 relativeDate: "1 minute ago", references: ["origin/main"], files: [file])
        let history: [GitListRow] = [
            .section(.init(group: .history, title: "COMMIT HISTORY", count: 1, collapsed: false)),
            .commit(.init(entry: commit, expanded: true, first: true, last: true, disabled: false,
                          hasStaged: false, canAI: true, runningAI: false)),
            .commitFile(commit, file, continues: false, disabled: false),
            .more(count: 1, busy: false, disabled: false)
        ]
        view.display(history, context: context)
        settle(view)
        require(requestedPages == 1, "visible load-more row did not request next page")
        view.display(history, context: context)
        settle(view)
        require(requestedPages == 1, "same page requested more than once")
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: "\r",
                                     charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        table.keyDown(with: enter)
        require(opened.last == history[2].id, "keyboard did not open selected commit file")
        print("PASS: \(changeCount) Git changes, \(visibleCount) visible rows, staged identity, stable layout/anchor, stale menu rejection, history paging and keyboard dispatch")
        window.close()
    }
}
