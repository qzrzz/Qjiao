import AppKit

@main
struct AppKitSystemTests {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await runTests() }
            catch { fatalError("System regression failed: \(error)") }
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { app.postEvent(event, atStart: true) }
        }
        app.run()
    }
    @MainActor
    static func runTests() async throws {
        L10n.shared.setLanguage(.english)
        var data = SystemPanelData()
        precondition(data.memoryPercentText == nil && data.memoryFraction == 0)
        data.snapshot.cpuUsagePercent = 42
        data.snapshot.memoryTotalBytes = 8 * 1024 * 1024 * 1024
        data.snapshot.memoryUsedBytes = 4 * 1024 * 1024 * 1024
        data.snapshot.diskTotalBytes = 1000
        data.snapshot.diskFreeBytes = 250
        precondition(data.memoryFraction == 0.5 && data.memoryPercentText == "50%")
        precondition(data.diskUsedFraction == 0.75 && data.diskPercentText == "75%")
        precondition(data.memoryTooltip!.contains("4.00 GB"))
        precondition(data.latencyText(.reachable(latencyMs: 1200), checking: false) == "1.2s")
        precondition(data.latencyText(.unreachable(reason: "timeout"), checking: true) == "...")
        precondition(ReachabilityBarMetrics.barHeight(for: .fail) == 1)
        precondition(abs(ReachabilityBarMetrics.barHeight(for: .ok(800)) - 0.8) < 0.001)
        let points = SystemSparklineView.points(values: [0, 0.5, 1], capacity: 2, in: NSRect(x: 1, y: 1, width: 70, height: 12))
        precondition(points.count == 2 && points[0].x == 1 && points[1].x == 71 && points[1].y < points[0].y)
        data.snapshot.localIPv4Address = "192.168.100.100"
        data.snapshot.publicIPv4Address = "123.123.123.123"
        data.snapshot.publicIPLocationEmoji = "🇯🇵"
        var calls: [String] = []
        var actions = SystemPanelActions()
        actions.deleteSite = { calls.append("delete:\($0)") }
        actions.copyText = { calls.append("copy:\($0)") }
        actions.probeSite = { calls.append("probe:\($0)") }
        let site = SystemReachabilityItem(id: UUID(), name: "Example", url: "https://example.test", method: .head, status: .reachable(latencyMs: 20), history: [.ok(20), .fail], lastError: "last failure")
        let row = SystemSiteRowView()
        row.configure(site, data: data, actions: actions, edit: { _ in })
        let menu = row.makeMenu()!
        var other = site
        other.id = UUID()
        other.lastError = nil
        row.configure(other, data: data, actions: actions, edit: { _ in })
        let delete = menu.items.first { $0.title == "Delete" }!
        NSApp.sendAction(delete.action!, to: delete.target, from: delete)
        precondition(calls.last == "delete:\(site.id)")
        let copy = menu.items.first { $0.title == "Copy error" }!
        NSApp.sendAction(copy.action!, to: copy.target, from: copy)
        precondition(calls.last == "copy:last failure")
        precondition(row.makeMenu()!.items.first { $0.title == "Copy error" }!.isEnabled == false)
        var commits: [String] = []
        let editor = SystemSiteEditor(site: nil) { name, url, method in commits.append("\(name)|\(url)|\(method.rawValue)") }
        precondition(editor.draft == nil && editor.alert.buttons[0].isEnabled == false)
        editor.nameField.stringValue = " Example "
        editor.urlField.stringValue = " https://example.test "
        editor.methodControl.selectedSegment = 1
        editor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        precondition(editor.draft!.0 == "Example" && editor.draft!.1 == "https://example.test" && editor.draft!.2 == .head)
        precondition(editor.alert.buttons[0].isEnabled)

        data.snapshot.reachability = (0..<200).map { index in
            SystemReachabilityItem(id: UUID(), name: "Site \(index)", url: "https://example.test/\(index)", method: .get, status: .unknown, history: [], lastError: nil)
        }
        let root = SystemPanelView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        window.contentView = root
        window.setContentSize(NSSize(width: 320, height: 200))
        root.configure(data, actions: actions)
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(100))
        root.layoutSubtreeIfNeeded()
        root.table.layoutSubtreeIfNeeded()
        if let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: "/tmp/qjiao-system-panel.png"))
            }
        }
        let narrowRows = root.table.numberOfRows
        precondition(narrowRows == 210, "Expected stacked IP, 200 sites, 10 header rows: \(narrowRows)")
        let localRow = (0..<root.table.numberOfRows).compactMap { root.table.view(atColumn: 0, row: $0, makeIfNecessary: false) as? SystemAddressRowView }.first!
        let token = localRow.subviews.compactMap { $0 as? SystemCopyTokenView }.first!
        token.subviews.compactMap { $0 as? NSButton }.first!.performClick(nil)
        precondition(calls.last == "copy:192.168.100.100")
        let visible = root.table.rows(in: root.table.visibleRect)
        precondition(visible.length < 30 && root.table.frame.height > 200)
        root.table.scrollRowToVisible(100)
        try await Task.sleep(for: .milliseconds(50))
        root.table.layoutSubtreeIfNeeded()
        precondition(root.table.view(atColumn: 0, row: 100, makeIfNecessary: false) is SystemSiteRowView)
        var available = 0
        root.table.enumerateAvailableRowViews { _, _ in available += 1 }
        precondition(available < 30, "Expected virtualization: \(available)")
        root.table.scrollRowToVisible(0)
        print("Native system table: 200 sites, \(available) available row views")
        window.setContentSize(NSSize(width: 800, height: 200))
        try await Task.sleep(for: .milliseconds(100))
        root.layoutSubtreeIfNeeded()
        precondition(root.table.numberOfRows == 209, "Wide IP should share a row")
        let header = root.table.view(atColumn: 0, row: 8, makeIfNecessary: true) as! SystemReachabilityHeaderView
        let popup = header.subviews.compactMap { $0 as? NSPopUpButton }.first!
        let originalMenu = popup.menu
        let originalMenuItem = popup.menu!.items[1]
        data.snapshot.cpuUsagePercent = 99
        root.configure(data, actions: actions)
        precondition(popup.menu === originalMenu && popup.menu!.items[1] === originalMenuItem)
        data.interval = .off
        root.configure(data, actions: actions)
        precondition(root.table.numberOfRows == 9)
        SidebarTypography.scale = 2
        root.configure(data, actions: actions)
        precondition(root.tableView(root.table, heightOfRow: 0) > 22)
        L10n.shared.setLanguage(.chineseSimplified)
        precondition(SystemPanelData().localIPHelp == "无本机 IPv4 地址")
        editor.present(on: window) {}
        editor.cancel()
        try await Task.sleep(for: .milliseconds(100))
        precondition(commits.isEmpty && editor.alert.window.sheetParent == nil)
        let accepted = SystemSiteEditor(site: nil) { name, url, method in commits.append("\(name)|\(url)|\(method.rawValue)") }
        accepted.nameField.stringValue = " Example "
        accepted.urlField.stringValue = " https://example.test "
        accepted.methodControl.selectedSegment = 1
        accepted.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        accepted.present(on: window) {}
        window.endSheet(accepted.alert.window, returnCode: .alertFirstButtonReturn)
        try await Task.sleep(for: .milliseconds(100))
        precondition(commits == ["Example|https://example.test|HEAD"])
        root.stop()
        window.close()
        print("PASS: system formatting, charts, frozen menu targets, editor validation/cancel, adaptive IP, 200-site native table and interval off")
    }
}
