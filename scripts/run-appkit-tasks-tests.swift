import AppKit

@main
struct AppKitTasksTests {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        L10n.shared.setLanguage(.english)
        var actions: [String] = []
        func task(_ id: String, status: UniversalScriptStatus = .idle, npm: Bool = true, port: Int? = nil) -> NativeTaskItem {
            NativeTaskItem(data: .init(id: id, name: id, tooltip: "command \(id)", status: status, port: port, isNpm: npm, hasPackageEditor: npm), run: { mode in actions.append("\(id):run:\(mode)") }, stop: { actions.append("\(id):stop") }, restart: { _ in actions.append("\(id):restart") }, editPackage: npm ? { actions.append("\(id):edit") } : nil, openPort: { actions.append("\(id):port") })
        }
        let card = NativeTaskCardView(frame: NSRect(x: 0, y: 0, width: 150, height: 22))
        card.configure(task("build"))
        card.layoutSubtreeIfNeeded()
        let play = card.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == "Run" }!
        play.performClick(nil)
        precondition(actions == ["build:run:normal"])
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let npmMenu = card.menu(for: event)!
        precondition(npmMenu.items.contains { $0.title == L10n.t("Edit package.json") })
        precondition(npmMenu.items.contains { $0.title == L10n.t("Run with --inspect") })
        // 卡片复用后，已展开的菜单仍绑定原任务。
        card.configure(task("other", npm: false))
        let inspect = npmMenu.items.first { $0.title == L10n.t("Run with --inspect") }!
        NSApp.sendAction(inspect.action!, to: inspect.target, from: inspect)
        precondition(actions.last == "build:run:withInspect")
        let otherMenu = card.menu(for: event)!
        precondition(!otherMenu.items.contains { $0.title == L10n.t("Run with --inspect") })
        card.configure(task("dev", status: .running, port: 3000))
        let stop = card.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == "Stop" }!
        stop.performClick(nil)
        precondition(actions.last == "dev:stop")
        let runningMenu = card.menu(for: event)!
        precondition(runningMenu.items.contains { $0.title == L10n.t("Restart") })
        card.configure(task("dev", status: .stopping))
        precondition(card.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }.isEmpty)

        SidebarTypography.scale = 2
        card.frame.size.height = SidebarTypography.rowMinHeight
        card.configure(task("Large task"))
        card.layoutSubtreeIfNeeded()
        let largeLabel = card.subviews.compactMap { $0 as? NSTextField }.first!
        precondition(largeLabel.frame.height >= ceil(largeLabel.font!.ascender - largeLabel.font!.descender))
        SidebarTypography.scale = 1

        let root = TasksCollectionView()
        root.frame = NSRect(x: 0, y: 0, width: 320, height: 180)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.contentView = root
        window.setContentSize(NSSize(width: 320, height: 180))
        let tasks = (0..<200).map { task("task\($0)") }
        root.configure(sections: [.init(id: "npm", title: "NPM", emptyText: "Empty", warning: nil, tasks: tasks)], hasProject: true)
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(50))
        root.layoutSubtreeIfNeeded()
        guard let scroll = root.subviews.compactMap({ $0 as? NSScrollView }).first,
              let collection = scroll.documentView as? NSCollectionView else { fatalError("Missing native task collection") }
        collection.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        root.layoutSubtreeIfNeeded()
        collection.layoutSubtreeIfNeeded()
        precondition(root.numberOfSections(in: collection) == 1)
        precondition(root.collectionView(collection, numberOfItemsInSection: 0) == 200)
        let size = root.collectionView(collection, layout: collection.collectionViewLayout!, sizeForItemAt: IndexPath(item: 0, section: 0))
        precondition(size.width <= collection.bounds.width / 2 && size.height == SidebarTypography.rowMinHeight)
        let firstFrame = collection.collectionViewLayout!.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))!.frame
        let secondFrame = collection.collectionViewLayout!.layoutAttributesForItem(at: IndexPath(item: 1, section: 0))!.frame
        precondition(abs(firstFrame.minY - secondFrame.minY) < 1 && secondFrame.minX > firstFrame.minX, "Two tasks must share a grid row")
        precondition(collection.frame.height >= collection.collectionViewLayout!.collectionViewContentSize.height)
        let visibleCount = collection.visibleItems().count
        precondition(visibleCount > 0 && visibleCount < 200, "Task collection must virtualize offscreen cards")
        let header = root.collectionView(collection, viewForSupplementaryElementOfKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: 0))
        (header.subviews.first as! NSButton).performClick(nil)
        precondition(root.collectionView(collection, numberOfItemsInSection: 0) == 0)
        try await Task.sleep(for: .milliseconds(30))
        collection.layoutSubtreeIfNeeded()
        precondition(collection.frame.height <= scroll.contentSize.height + 60, "Collapsed sections must shrink the scrolling document")
        root.configure(sections: [], hasProject: true)
        root.configure(sections: [.init(id: "npm", title: "NPM", emptyText: "Empty", warning: nil, tasks: tasks)], hasProject: true)
        precondition(root.collectionView(collection, numberOfItemsInSection: 0) == 200, "A newly nonempty section must expand")
        root.configure(sections: [.init(id: "just", title: "JUST", emptyText: "Empty", warning: "Missing tool", tasks: [])], hasProject: true)
        precondition(root.collectionView(collection, numberOfItemsInSection: 0) == 2)
        root.configure(sections: [], hasProject: false)
        precondition(root.numberOfSections(in: collection) == 0 && scroll.isHidden)
        window.orderOut(nil)
        print("PASS: native task actions/status/context capture, npm-only modes, two-column virtualization, collapse/re-expand, warnings, enlarged fonts and empty state (visible \(visibleCount)/200)")
    }
}
