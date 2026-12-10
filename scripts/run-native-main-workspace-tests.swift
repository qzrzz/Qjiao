import AppKit
import Combine

@main
struct NativeMainWorkspaceTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let suite = "qjiao.native-main-tests.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        for tabCount in [1, 2, 3, 12, 100] {
            for width in [8.0, 319, 320, 482, 630, 726.5, 1000] {
                let uniform = TabStripMetrics.wrapFilledWidth(tabCount: tabCount, availableWidth: width)
                let expected = TabStripMetrics.wrapRowCount(widths: Array(repeating: uniform, count: tabCount), availableWidth: width)
                precondition(TabStripMetrics.wrapRowCount(tabCount: tabCount, availableWidth: width) == expected)
            }
        }
        let first = TerminalSession()
        let second = TerminalSession()
        let dormant = TerminalSession()
        dormant.isInitialized = false
        let current = PaneTab(content: .session(first))
        let next = PaneTab(content: .session(second))
        let project = WorkspaceProject([current, next, PaneTab(content: .session(dormant))])
        let manager = TerminalManager()
        manager.projects = [project]
        manager.selectedProjectID = project.id
        manager.isPanelVisible = true

        let chrome = NSView()
        let inspector = NSView()
        let drag = TabSplitDragController()
        let root = NativeMainWorkspaceView(manager: manager, preferences: preferences, splitDrag: drag,
                                           header: chrome, rightSidebar: inspector) { NSView() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 700), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.orderFront(nil)
        await settle(root)
        let workspace = root.subviews.compactMap { $0 as? PaneWorkspaceView }.first!
        let parking = root.subviews.compactMap { $0 as? TerminalParkingContainerView }.first!
        precondition(chrome.frame.minX == 220 && inspector.frame.width == 241)
        precondition(workspace.tab === current && first.terminalView.superview is TerminalPaneView)
        precondition(parking.subviews == [second.terminalView] && dormant.terminalView.superview == nil)
        let originalTile = first.terminalView.superview?.superview
        let originalDrop = drag.paneFrames[current.focusedPaneID]!
        precondition(originalDrop.minX == 0 && originalDrop.minY == chrome.frame.height)

        let grips = root.subviews.compactMap { $0 as? NativeSidebarWidthGrip }
        let left = grips.first { $0.direction == 1 }!
        let right = grips.first { $0.direction == -1 }!
        func event(_ type: NSEvent.EventType, x: CGFloat, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 300), modifierFlags: [],
                               timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                               clickCount: clicks, pressure: 1)!
        }
        let baseline = chrome.frame.minX
        var notifications = 0
        let changes = manager.objectWillChange.sink { notifications += 1 }
        left.mouseDown(with: event(.leftMouseDown, x: 220))
        for offset in 1...50 {
            left.mouseDragged(with: event(.leftMouseDragged, x: 220 + CGFloat(offset)))
        }
        precondition(chrome.frame.minX == baseline + 50 && notifications == 0)
        precondition(preferences.object(forKey: "leftSidebarWidth") == nil)
        precondition(originalTile === first.terminalView.superview?.superview)
        left.mouseUp(with: event(.leftMouseUp, x: 270))
        precondition(preferences.double(forKey: "leftSidebarWidth") == 270)
        left.mouseDown(with: event(.leftMouseDown, x: 270, clicks: 2))
        precondition(chrome.frame.minX == baseline && preferences.double(forKey: "leftSidebarWidth") == 220)
        right.mouseDown(with: event(.leftMouseDown, x: 1159))
        right.mouseDragged(with: event(.leftMouseDragged, x: 1099))
        precondition(inspector.frame.width == 301 && preferences.object(forKey: "rightSidebarWidth") == nil)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        await settle(root)
        precondition(inspector.frame.width == 241 && preferences.object(forKey: "rightSidebarWidth") == nil)

        project.selectedTabID = next.id
        await settle(root)
        precondition(workspace.tab === next && second.terminalView.superview is TerminalPaneView)
        precondition(first.terminalView.superview === parking)
        dormant.isInitialized = true
        await settle(root)
        precondition(dormant.terminalView.superview === parking)

        let singleRow = chrome.frame.height
        AppSettings.shared.tabsLayoutMode = .wrap
        project.tabs += (0..<12).map { PaneTab(content: .file(FileTab("file \($0)"))) }
        await settle(root)
        precondition(chrome.frame.height > singleRow)
        precondition(drag.paneFrames[next.focusedPaneID]?.minY == chrome.frame.height)
        let splitPane = Pane(content: .file(FileTab("Split")))
        next.split(splitPane, toward: .right)
        await settle(root)
        precondition(drag.paneFrames[next.allPanes[0].id]?.minY == chrome.frame.height + 10)
        precondition(drag.paneFrames[splitPane.id] != nil)
        manager.isLeftSidebarVisible = false
        await settle(root)
        precondition(chrome.frame.minX == 0 && left.isHidden)

        manager.isCommandPaletteVisible = true
        await settle(root)
        let palette = root.subviews.compactMap { $0 as? CommandPalettePanelView }.first!
        precondition(palette.frame == root.bounds)
        palette.onDismiss()
        await settle(root)
        precondition(palette.stopped && palette.superview == nil && manager.restoredFocus == 1)

        project.tabs = []
        await settle(root)
        let empty = root.subviews.compactMap { $0 as? NativeWorkspaceEmptyView }.first!
        let glass = empty.subviews.compactMap { $0 as? NSGlassEffectView }.first!
        precondition(!empty.isHidden && glass.frame.width >= 140)
        (glass.contentView as? NSButton)?.performClick(nil)
        precondition(manager.createdSessions == 1)
        manager.selectedProjectID = nil
        await settle(root)
        (glass.contentView as? NSButton)?.performClick(nil)
        precondition(manager.createdProjects == 1)
        window.contentView = nil
        precondition(workspace.tab == nil && parking.subviews.isEmpty && drag.paneFrames.isEmpty)
        window.close()
        withExtendedLifetime(changes) {}
        print("PASS: native main layout, tab coordinates, resized sidebars with one commit, cancellation, parking, wrap, palette and empty state")
    }

    static func settle(_ root: NSView) async {
        try? await Task.sleep(for: .milliseconds(18))
        root.layoutSubtreeIfNeeded()
    }
}
