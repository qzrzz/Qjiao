import AppKit

@main
struct NativeRightSidebarTest {
    static func settle(_ view: NSView) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.14))
        view.layoutSubtreeIfNeeded()
    }

    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    static func require(_ assertion: @autoclosure () -> Bool, _ message: String) {
        if !assertion() { fatalError(message) }
    }

    static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        let suite = "com.qjiao.right-sidebar-test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = TerminalManager()
        let sidebar = NativeRightSidebarView(manager: manager, preferences: defaults)
        let window = NSWindow(contentRect: NSRect(x: 60, y: 70, width: 260, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sidebar
        window.makeKeyAndOrderFront(nil)
        settle(sidebar)
        let chrome = sidebar.subviews.first as! NativeRightSidebarChrome
        func button(_ name: String) -> NSButton {
            views(chrome).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == name }!
        }
        require(views(chrome).filter { $0 is NSGlassEffectView }.count == 1, "glass segmentation")
        require(chrome.bottomContent.subviews.first is SystemPanelView, "System did not mount")
        let original = chrome.topContent.subviews.first
        require(original is NativeFileTreePanelView, "native files panel did not mount")
        let session = manager.selectedSession!
        session.workingDirectory = "/a/nested"
        manager.objectWillChange.send()
        settle(sidebar)
        require(manager.panelTab == .cwd && chrome.topContent.subviews.first === original, "CWD switch changed host")
        require(NativeFileTreePanelView.refreshCount > 0, "CWD switch did not refresh files panel")
        require(FileTreeModel.roots.last == "/a/nested", "CWD path not synced")
        button("Info").performClick(nil)
        require(manager.panelTab == .cwd && button("Info").isAccessibilitySelected(), "selection highlight was delayed")
        settle(sidebar)
        require(chrome.topContent.subviews.first is SessionInfoPanelView, "Info did not mount natively")
        require(SessionInfoModel.cwdValues.last == "/a/nested", "Info cwd not synced")
        button("Git").performClick(nil)
        manager.panelTab = .project
        settle(sidebar)
        require(manager.panelTab == .project && SessionInfoPanelBinding.stops == 1, "stale click beat external selection")
        let projectView = chrome.topContent.subviews.first as? NativeProjectPanelView
        require(projectView?.project === manager.selectedProject, "Project did not mount natively")
        button("Git").performClick(nil)
        settle(sidebar)
        let gitView = chrome.topContent.subviews.first as? NativeGitPanelView
        require(gitView?.project === manager.selectedProject, "Git did not mount through the native route")
        manager.selectedProject = Project()
        settle(sidebar)
        require(gitView === chrome.topContent.subviews.first && gitView?.project === manager.selectedProject,
                "Git view did not rebind in place on project change")
        manager.panelTab = .project
        settle(sidebar)
        require((chrome.topContent.subviews.first as? NativeProjectPanelView)?.project === manager.selectedProject,
                "Project view did not bind to switched project")

        button("Note").performClick(nil)
        let note = chrome.bottomContent.subviews.first
        require(note is NoteEditorView, "Note did not mount natively")
        require(NoteModel.projectBindings.last! == manager.selectedProject?.id, "note bound to wrong project")
        let grip = chrome.subviews.first { $0.accessibilityRole() == .splitter }!
        func mouse(_ type: NSEvent.EventType, at point: NSPoint, count: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                               clickCount: count, pressure: 1)!
        }
        let start = grip.convert(NSPoint(x: 15, y: 3), to: nil)
        let end = start.offsetBy(dx: 0, dy: 48)
        let initialTop = chrome.topContent.frame.height
        grip.mouseDown(with: mouse(.leftMouseDown, at: start))
        grip.mouseDragged(with: mouse(.leftMouseDragged, at: end))
        require(chrome.topContent.frame.height < initialTop && chrome.bottomContent.subviews.first === note,
                "split preview did not resize in place")
        require(defaults.object(forKey: "rightSidebarTopFraction") == nil, "drag persisted before mouse up")
        grip.mouseUp(with: mouse(.leftMouseUp, at: end))
        settle(sidebar)
        require(defaults.double(forKey: "rightSidebarTopFraction") < 0.70, "split commit missing")
        let beforeReset = grip.convert(NSPoint(x: 15, y: 3), to: nil)
        grip.mouseDown(with: mouse(.leftMouseDown, at: beforeReset, count: 2))
        settle(sidebar)
        require(defaults.double(forKey: "rightSidebarTopFraction") == 0.70, "double-click did not reset")
        let cancelStart = grip.convert(NSPoint(x: 15, y: 3), to: nil)
        let cancelEnd = cancelStart.offsetBy(dx: 0, dy: 32)
        grip.mouseDown(with: mouse(.leftMouseDown, at: cancelStart))
        grip.mouseDragged(with: mouse(.leftMouseDragged, at: cancelEnd))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        grip.mouseUp(with: mouse(.leftMouseUp, at: cancelEnd))
        settle(sidebar)
        require(defaults.double(forKey: "rightSidebarTopFraction") == 0.70, "focus loss committed split preview")
        button("Note").performClick(nil)
        require(chrome.bottomContent.subviews.isEmpty && defaults.bool(forKey: "rightSidebarBottomCollapsed"),
                "selected bottom tab did not collapse")
        require(NoteModel.flushCount > 0, "tab collapse did not flush the editor")
        button("Tasks").performClick(nil)
        require(chrome.bottomContent.subviews.first is TasksCollectionView && !defaults.bool(forKey: "rightSidebarBottomCollapsed"),
                "another bottom tab did not expand")
        let initialTasks = TasksPanelBinding.projectBindings.count
        manager.objectWillChange.send()
        settle(sidebar)
        require(TasksPanelBinding.projectBindings.count == initialTasks, "unrelated manager update rebound all tasks")
        let next = Project()
        manager.selectedProject = next
        settle(sidebar)
        require(TasksPanelBinding.projectBindings.last == next.id, "tasks did not switch project")
        manager.isPanelVisible = false
        settle(sidebar)
        require(chrome.bottomContent.subviews.isEmpty && GitStatusModel.enabledFlags.last == false,
                "hidden sidebar kept visible panes or Git monitoring")
        manager.isPanelVisible = true
        settle(sidebar)
        require(chrome.bottomContent.subviews.first is TasksCollectionView && GitStatusModel.enabledFlags.last == true,
                "sidebar did not restore preferences on show")
        sidebar.isHidden = true
        require(chrome.bottomContent.subviews.isEmpty && GitStatusModel.enabledFlags.last == false,
                "AppKit visibility did not stop monitoring")
        sidebar.isHidden = false
        require(chrome.bottomContent.subviews.first is TasksCollectionView, "AppKit visibility did not restore tasks")
        window.contentView = NSView()
        require(GitStatusModel.enabledFlags.last == false, "detached sidebar did not stop monitoring")
        print("PASS: native right sidebar, glass tabs, CWD identity, delayed selection, split drag/commit/reset, note flush, task binding and hide lifecycle")
    }
}

private extension NSPoint {
    func offsetBy(dx: CGFloat, dy: CGFloat) -> NSPoint { NSPoint(x: x + dx, y: y + dy) }
}
