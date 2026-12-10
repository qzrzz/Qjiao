import AppKit

@main
struct AppKitInfoTests {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await runTests() } catch { fatalError("Info regression failed: \(error)") }
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { app.postEvent(event, atStart: true) }
        }
        app.run()
    }
    @MainActor
    static func runTests() async throws {
        L10n.shared.setLanguage(.english)
        var calls: [String] = []
        func process(_ pid: pid_t, cpu: Double = 2) -> SessionInfoProcessItem {
            .init(data: .init(pid: pid, name: "node", executable: "/usr/local/bin/node", cpu: cpu, memoryKB: 1024), kill: { calls.append("kill:\(pid):\($0)") }, copy: { calls.append("copy:\($0)") })
        }
        func port(_ value: Int, pid: pid_t = 100) -> SessionInfoPortItem {
            .init(data: .init(port: value, pid: pid, rootShellPid: 1, processName: "node"), kill: { calls.append("port-kill:\(pid):\($0)") }, copy: { calls.append("copy:\($0)") }, open: { calls.append("open:\(value)") })
        }
        let processView = SessionInfoProcessView(frame: NSRect(x: 0, y: 0, width: 300, height: 28))
        processView.configure(process(100))
        let processMenu = processView.makeMenu()!
        processView.configure(process(200))
        let force = processMenu.items.first { $0.title == "Force Kill" }!
        NSApp.sendAction(force.action!, to: force.target, from: force)
        precondition(calls.last == "kill:100:true")
        let copyPid = processMenu.items.first { $0.title == "Copy PID" }!
        NSApp.sendAction(copyPid.action!, to: copyPid.target, from: copyPid)
        precondition(calls.last == "copy:100")
        let portView = SessionInfoPortView(frame: NSRect(x: 0, y: 0, width: 300, height: 28))
        portView.configure(port(3000))
        let portMenu = portView.makeMenu()!
        portView.configure(port(4000, pid: 200))
        NSApp.sendAction(portMenu.items[0].action!, to: portMenu.items[0].target, from: portMenu.items[0])
        precondition(calls.last == "open:3000")
        portView.subviews.compactMap { $0 as? NSButton }.first!.performClick(nil)
        precondition(calls.last == "open:4000")
        let choice = { (id: String, selected: Bool) in SidebarToolChoice(id: id, name: id, icon: NSImage(systemSymbolName: "terminal", accessibilityDescription: nil), selected: selected, open: { calls.append("tool:\(id)") }) }
        let tool = SidebarToolButtonView()
        tool.configure(.init(id: "editor", title: "Editor", choices: [choice("A", true), choice("B", false)], enabled: true))
        let toolMenu = tool.makeMenu()!
        precondition(toolMenu.items[0].state == .on && toolMenu.items[1].state == .off)
        tool.configure(.init(id: "ai", title: "AI", choices: [choice("C", true)], enabled: true))
        NSApp.sendAction(toolMenu.items[1].action!, to: toolMenu.items[1].target, from: toolMenu.items[1])
        precondition(calls.last == "tool:B")

        var data = SessionInfoContent()
        data.header.title = "zsh"
        data.header.subtitle = "pid 12345"
        data.header.path = "/tmp/project"
        data.header.displayedPath = "/tmp/project"
        data.refresh = { calls.append("refresh") }
        data.copyPath = { calls.append("copy-path") }
        data.agent = .init(kind: .codex, status: .working)
        data.tools = [.init(id: "editor", title: "Editor", choices: [choice("VS Code", true), choice("Other", false)], enabled: true)]
        let tasks = (0..<200).map { index in
            NativeTaskItem(data: .init(id: "task\(index)", name: "Task \(index)", tooltip: "test", status: .idle, port: nil, isNpm: true, hasPackageEditor: false), run: { _ in calls.append("task:\(index)") }, stop: {}, restart: { _ in })
        }
        data.tasks = [.init(id: "npm", title: "NPM SCRIPTS", emptyText: "Empty", warning: nil, tasks: tasks)]
        data.processes = (100..<1100).map { process(pid_t($0)) }
        data.ports = (3000..<3200).map { port($0) }
        let root = SessionInfoPanelView()
        root.configure(data)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 450), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        var visibility: [Bool] = []
        var iconTicks = 0
        let poller = SidebarVisiblePoller(interval: 0.02)
        poller.onTick = { iconTicks += 1 }
        root.onVisibilityChanged = { visibility.append($0); poller.setActive($0) }
        window.contentView = root
        window.setContentSize(NSSize(width: 320, height: 450))
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(100))
        root.layoutSubtreeIfNeeded()
        root.table.layoutSubtreeIfNeeded()
        precondition(root.table.numberOfRows == 1305)
        let firstPair = root.table.view(atColumn: 0, row: 3, makeIfNecessary: false) as! InfoTaskPairView
        firstPair.layoutSubtreeIfNeeded()
        let cards = firstPair.subviews.compactMap { $0 as? NativeTaskCardView }
        precondition(cards.count == 2 && cards[0].frame.minY == cards[1].frame.minY && cards[0].frame.minX != cards[1].frame.minX)
        let visible = root.table.rows(in: root.table.visibleRect).length
        let scroll = root.subviews.compactMap { $0 as? NSScrollView }.first!
        let initialOrigin = scroll.contentView.bounds.origin
        let cgScroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -300, wheel2: 0, wheel3: 0)!
        scroll.scrollWheel(with: NSEvent(cgEvent: cgScroll)!)
        try await Task.sleep(for: .milliseconds(50))
        precondition(scroll.contentView.bounds.origin != initialOrigin, "Hidden indicators must preserve wheel scrolling")
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        try await Task.sleep(for: .milliseconds(50))
        precondition(visible < 50 && root.table.frame.height > 450)
        // 滚回顶部后重新记录可见实例，再验证普通采样不会重建它。
        root.table.layoutSubtreeIfNeeded()
        let stableItem = root.table.view(atColumn: 0, row: 3, makeIfNecessary: false)!
        data.processes[0] = process(100, cpu: 50)
        root.configure(data)
        precondition(root.table.view(atColumn: 0, row: 3, makeIfNecessary: false) === stableItem)
        let collapse = root.table.view(atColumn: 0, row: 2, makeIfNecessary: false)!
        collapse.subviews.compactMap { $0 as? NSButton }.first!.performClick(nil)
        precondition(root.table.numberOfRows == 1205)
        root.configure(data)
        precondition(root.table.numberOfRows == 1205)
        data.tasks = []
        root.configure(data)
        data.tasks = [.init(id: "npm", title: "NPM SCRIPTS", emptyText: "Empty", warning: nil, tasks: tasks)]
        root.configure(data)
        precondition(root.table.numberOfRows == 1305)
        SidebarTypography.scale = 2
        root.configure(data)
        root.layoutSubtreeIfNeeded()
        precondition(root.header.preferredHeight > 90)
        root.header.layoutSubtreeIfNeeded()
        for child in root.header.subviews where !child.isHidden { precondition(child.frame.maxY <= root.header.bounds.height) }
        SidebarTypography.scale = 1
        data.tasks[0] = .init(id: "npm", title: "NPM SCRIPTS", emptyText: "Empty", warning: nil, tasks: Array(tasks.prefix(4)))
        data.processes = Array(data.processes.prefix(2))
        data.ports = Array(data.ports.prefix(2))
        root.configure(data)
        root.layoutSubtreeIfNeeded()
        root.table.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        precondition(root.header.frame.height > 50 && scroll.frame.minY >= root.header.frame.maxY)
        root.header.layoutSubtreeIfNeeded()
        for child in root.header.subviews where !child.isHidden { precondition(child.frame.maxY <= root.header.bounds.height) }
        root.needsDisplay = true
        root.header.needsDisplay = true
        root.displayIfNeeded()
        if let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) { try png.write(to: URL(fileURLWithPath: "/tmp/qjiao-info-panel.png")) }
        }
        precondition(iconTicks > 0)
        root.isHidden = true
        let hiddenTicks = iconTicks
        try await Task.sleep(for: .milliseconds(80))
        precondition(iconTicks == hiddenTicks)
        precondition(visibility.last == false)
        root.isHidden = false
        precondition(visibility.last == true)
        L10n.shared.setLanguage(.chineseSimplified)
        processView.configure(process(1))
        precondition(processView.makeMenu()!.items[0].title == L10n.t("Terminate"))
        window.close()
        poller.setActive(false)
        print("Native Info table: 200 tasks + 1000 processes + 200 ports, \(visible) visible items")
        print("PASS: frozen process/tool/port menus, current open action, native task columns, item reuse, collapse/restore, large fonts and visibility")
    }
}
