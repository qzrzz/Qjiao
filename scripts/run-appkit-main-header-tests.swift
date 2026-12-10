import AppKit

@main
struct AppKitMainHeaderTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let tabs = (0..<80).map { PaneTab(content: .file(FileTab("Source \($0).swift"))) }
        let project = Project(tabs: tabs)
        let manager = TerminalManager()
        manager.selectedProject = project
        let drag = TabSplitDragController()
        let bounds = NSRect(x: 0, y: 0, width: 800, height: 550)
        let root = HeaderTestRoot(frame: bounds)
        root.wantsLayer = true
        let header = NativeMainHeaderView(manager: manager, splitDrag: drag)
        root.addSubview(header)
        func layout(_ mode: TabsLayoutMode) async {
            AppSettings.shared.tabsLayoutMode = mode
            try? await Task.sleep(for: .milliseconds(35))
            let metrics = MainHeaderLayout(width: bounds.width, mode: mode, tabCount: project.tabs.count,
                                           hasProject: true, showsLeftToggle: false, isPaneZoomed: false)
            header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: metrics.height)
            root.layoutSubtreeIfNeeded()
        }
        let window = NSWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.orderFront(nil)
        defer { window.close() }

        func nodes(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(nodes) }
        func cells() -> [NativeHeaderTabView] { nodes(header).compactMap { $0 as? NativeHeaderTabView } }
        func cell(_ tab: PaneTab) -> NativeHeaderTabView {
            cells().first { $0.accessibilityLabel() == tab.displayTitle }!
        }
        func event(_ kind: NSEvent.EventType, at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: kind, location: header.convert(point, to: nil), modifierFlags: [],
                               timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                               clickCount: 1, pressure: 1)!
        }
        func center(_ cell: NativeHeaderTabView) -> NSPoint {
            header.convert(NSPoint(x: cell.bounds.midX, y: cell.bounds.midY), from: cell)
        }

        await layout(.elastic)
        let glass = nodes(header).compactMap { $0 as? NSGlassEffectView }.first!
        let diagnostic = "header=\(header.frame), glass=\(glass.frame), hidden=\(glass.isHidden), cells=\(cells().compactMap { $0.accessibilityLabel() }.sorted()), current=\(String(describing: project.selectedTabID)), expected=\(tabs[0].id)"
        precondition(!glass.isHidden && glass.frame == cell(tabs[0]).frame, diagnostic)
        precondition(cells().count < 35)
        let count = cells().count
        let first = cell(tabs[0])
        let second = cell(tabs[1])
        let origin = center(second)
        second.mouseDown(with: event(.leftMouseDown, at: origin))
        second.mouseUp(with: event(.leftMouseUp, at: origin))
        await layout(.elastic)
        precondition(project.selectedTabID == tabs[1].id && cell(tabs[0]) === first && cells().count <= count + 1)

        await layout(.scroll)
        let a = cell(tabs[0])
        let b = cell(tabs[1])
        let start = center(a)
        let destination = center(b)
        a.mouseDown(with: event(.leftMouseDown, at: start))
        let moved = NSPoint(x: destination.x + 15, y: destination.y)
        a.mouseDragged(with: event(.leftMouseDragged, at: moved))
        precondition(project.tabs.prefix(2).map(\.id) == [tabs[1].id, tabs[0].id])
        a.mouseUp(with: event(.leftMouseUp, at: moved))
        precondition(drag.sourceTabID == nil)

        let activePane = tabs[1].focusedPaneID
        drag.paneFrames[activePane] = NSRect(x: 0, y: header.frame.height, width: 800, height: 490)
        let from = cell(tabs[0])
        let pathStart = center(from)
        let drop = NSPoint(x: 780, y: 270)
        from.mouseDown(with: event(.leftMouseDown, at: pathStart))
        from.mouseDragged(with: event(.leftMouseDragged, at: drop))
        precondition(drag.dropTarget == .init(paneID: activePane, edge: .right))
        from.mouseUp(with: event(.leftMouseUp, at: drop))
        precondition(project.merges.count == 1 && project.merges[0].0 == tabs[0].id && drag.sourceTabID == nil)

        await layout(.wrap)
        let scroll = nodes(header).compactMap { $0 as? NSScrollView }.first!
        precondition(scroll.frame.height == 96)
        precondition(cells().count <= 16 && scroll.documentView!.bounds.height > scroll.frame.height)
        project.selectTab(tabs.last!.id)
        await layout(.wrap)
        precondition(scroll.contentView.bounds.minY > 0 && !glass.isHidden)
        _ = cell(tabs.last!)
        for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            window.appearance = NSAppearance(named: appearance)
            header.effectiveAppearance.performAsCurrentDrawingAppearance {
                root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            }
            root.layoutSubtreeIfNeeded()
            let crop = root.convert(header.bounds, from: header)
            let image = root.bitmapImageRepForCachingDisplay(in: crop)!
            root.cacheDisplay(in: crop, to: image)
            let png = image.representation(using: .png, properties: [:])!
            try png.write(to: URL(fileURLWithPath: "/tmp/qjiao-native-header-\(name).png"))
        }

        let list = NativeHeaderTabListController(project: project)
        precondition(list.view.subviews.contains { $0 is NSScrollView })
        precondition(list.preferredContentSize.width == 440)
        let tab = cell(tabs.last!)
        let menu = tab.menu(for: event(.rightMouseDown, at: center(tab)))!
        precondition(menu.item(withTitle: L10n.t("Rename…")) != nil)
        precondition(menu.item(withTitle: L10n.t("Close Tabs to the Right"))?.isEnabled == false)
        let rename = menu.item(withTitle: L10n.t("Rename…"))!
        precondition(NSApp.sendAction(rename.action!, to: rename.target, from: rename))
        try await Task.sleep(for: .milliseconds(30))
        guard let field = nodes(tab).compactMap({ $0 as? NSTextField }).first(where: { $0.delegate === tab }) else {
            preconditionFailure("Inline editor missing, attached=\(tab.window === window), editing=\(tab.isRenaming)")
        }
        if let editor = field.currentEditor() { editor.string = "Renamed Tab" }
        else { field.stringValue = "Renamed Tab" }
        tab.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        precondition(tabs.last!.customName == "Renamed Tab")
        print("PASS: native header glass, elastic reuse, click selection, reorder, split drag, wrapped scrolling, and tab menus")
    }
}

private final class HeaderTestRoot: NSView {
    override var isFlipped: Bool { true }
}
