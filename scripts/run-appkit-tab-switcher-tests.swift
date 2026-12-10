import AppKit

@main
struct AppKitTabSwitcherTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let frame = NSRect(x: 0, y: 0, width: 630, height: 410)
        let host = NativeTabSwitcherView(frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        let dormant = TerminalSession(initialized: false)
        let terminal = TerminalSession(initialized: true)
        let faraway = TerminalSession(initialized: true)
        let file = FileTab("source.swift")
        file.isDirty = true
        let tabs: [PaneTab] = [
            PaneTab(content: .session(dormant)),
            PaneTab(content: .session(terminal)),
            PaneTab(content: .file(file)),
            PaneTab(content: .browser(BrowserTab())),
            PaneTab(content: .diff(DiffTab())),
        ] + (0..<90).map { PaneTab(content: .file(FileTab("File \($0).swift"))) } + [PaneTab(content: .session(faraway))]
        let project = Project(tabs: tabs)
        let manager = TerminalManager()
        manager.selectedProject = project
        host.configure(manager: manager)
        let controller = host.controller

        func event(_ type: NSEvent.EventType = .keyDown, flags: NSEvent.ModifierFlags = [.control],
                   key: UInt16 = 48) -> NSEvent {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: window.windowNumber, context: nil, characters: "",
                             charactersIgnoringModifiers: "", isARepeat: false, keyCode: key)!
        }
        func visible() -> [NativeTabSwitcherCard] {
            descendants(host).compactMap { $0 as? NativeTabSwitcherCard }
        }
        func press(_ value: NSEvent) {
            precondition(controller.handle(value, manager: manager))
            host.layoutSubtreeIfNeeded()
        }

        precondition(host.hitTest(NSPoint(x: 315, y: 205)) == nil)
        press(event())
        let glass = host.subviews.compactMap { $0 as? NSGlassEffectView }.first!
        precondition(!glass.isHidden && host.hitTest(NSPoint(x: glass.frame.midX, y: glass.frame.midY)) != nil)
        precondition(host.hitTest(NSPoint(x: 1, y: 1)) == nil)
        precondition(controller.highlightedTabID == tabs[0].id && project.selectedTabID == tabs[0].id)
        precondition(!visible().isEmpty && visible().count <= 9)
        let initial = Set(visible().map(ObjectIdentifier.init))
        press(event())
        precondition(controller.highlightedTabID == tabs[1].id && project.selectedTabID == tabs[0].id)
        precondition(Set(visible().map(ObjectIdentifier.init)) == initial)
        controller.highlight(tabs[2].id, in: project)
        precondition(controller.highlightedTabID == tabs[1].id)
        let mouse = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: 200, y: 200), modifierFlags: [.control],
                                      timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                      eventNumber: 1, clickCount: 0, pressure: 0)!
        precondition(!controller.handle(mouse, manager: manager))
        controller.highlight(tabs[2].id, in: project)
        precondition(controller.highlightedTabID == tabs[2].id && project.selectedTabID == tabs[0].id)
        try await Task.sleep(for: .milliseconds(70))
        precondition(dormant.previewReads == 0 && terminal.previewReads == 1 && faraway.previewReads == 0)
        precondition(controller.terminalPreviews[terminal.id] == "$ git status\nReady")
        try snapshot(host, name: "qjiao-native-tab-switcher-light.png")
        window.appearance = NSAppearance(named: .darkAqua)
        try snapshot(host, name: "qjiao-native-tab-switcher-dark.png")
        press(event(.flagsChanged, flags: []))
        precondition(project.selectedTabID == tabs[2].id && !controller.isPresented && visible().isEmpty)

        project.selectTab(tabs[0].id)
        press(event())
        press(event(flags: [.control, .shift]))
        precondition(controller.highlightedTabID == tabs.last?.id)
        try await Task.sleep(for: .milliseconds(70))
        precondition(faraway.previewReads == 1)
        precondition(visible().count <= 9)
        precondition(!initial.isDisjoint(with: Set(visible().map(ObjectIdentifier.init))))
        press(event(flags: [], key: 53))
        precondition(project.selectedTabID == tabs[0].id && !controller.isPresented)

        AppSettings.shared.tabSwitcherSortByRecency = true
        press(event())
        precondition(controller.highlightedTabID == tabs[tabs.count - 2].id)
        press(event(.flagsChanged, flags: []))
        precondition(project.selectedTabID == tabs[tabs.count - 2].id)
        press(event())
        let first = visible().first!
        precondition(first.accessibilityPerformPress() && !controller.isPresented)
        press(event())
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        precondition(!controller.isPresented && visible().isEmpty)
        press(event())
        host.detach()
        precondition(!controller.isPresented && visible().isEmpty)
        window.close()
        print("PASS: native Ctrl-Tab glass, commit/cancel, pointer gating, MRU, viewport reuse and lazy terminal preview capture")
    }

    static func snapshot(_ host: NSView, name: String) throws {
        host.layoutSubtreeIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let url = URL(fileURLWithPath: "/tmp").appendingPathComponent(name)
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }

    static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
