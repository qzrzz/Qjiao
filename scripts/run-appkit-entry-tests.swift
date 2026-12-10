import AppKit

@main
struct AppKitEntryTests {
    static func main() {
        let app = FixtureApplication.shared
        app.setActivationPolicy(.regular)
        let harness = LaunchHarness()
        app.delegate = harness
        withExtendedLifetime(harness) { app.run() }
    }

    final class FixtureApplication: NSApplication {
        weak var suppliedKeyWindow: NSWindow?
        override var keyWindow: NSWindow? { suppliedKeyWindow ?? super.keyWindow }
    }

    final class LaunchHarness: NSObject, NSApplicationDelegate {
        let delegate = QjiaoApplicationDelegate()
        func applicationDidFinishLaunching(_ notification: Notification) {
            let app = NSApplication.shared
            app.delegate = delegate
            TerminalManager.restores = 1
            delegate.applicationDidFinishLaunching(notification)
            app.activate(ignoringOtherApps: true)
            Task { @MainActor in
                try await AppKitEntryTests.exercise(app, delegate: delegate)
                exit(0)
            }
        }
    }

    static func exercise(_ app: NSApplication, delegate: QjiaoApplicationDelegate) async throws {
        precondition((app.servicesProvider as? QjiaoApplicationDelegate) === delegate)
        precondition(TerminalManager.managers.count == 2)
        let first = TerminalManager.managers[0]
        let second = TerminalManager.managers[1]
        let firstWindow = first.window!
        let secondWindow = second.window!
        precondition(firstWindow !== secondWindow && firstWindow.identifier?.rawValue == "main")
        precondition(firstWindow.styleMask.contains(.fullSizeContentView) && !firstWindow.isMovable && !firstWindow.isOpaque)

        firstWindow.makeKeyAndOrderFront(nil)
        firstWindow.makeKey()
        let fixture = app as! FixtureApplication
        let useSuppliedFocus = app.keyWindow !== firstWindow
        if useSuppliedFocus {
            print("Focus fixture used (active=\(app.isActive), canBecomeKey=\(firstWindow.canBecomeKey), firstIsKey=\(firstWindow.isKeyWindow))")
            fixture.suppliedKeyWindow = firstWindow
        }
        precondition(app.keyWindow === firstWindow)
        func lookup(_ title: String, in menu: NSMenu) -> NSMenuItem {
            guard let match = menu.item(withTitle: L10n.t(title)) else {
                fatalError("Missing \(title) in \(menu.title): \(menu.items.map(\.title))")
            }
            return match
        }
        func invoke(_ item: NSMenuItem) {
            precondition(app.sendAction(item.action!, to: item.target, from: item))
        }
        let main = app.mainMenu!
        let file = lookup("File", in: main).submenu!
        let new = lookup("New Session", in: file)
        precondition(new.keyEquivalent == "t")
        invoke(new)
        precondition(first.actions == ["newSession"] && second.actions.isEmpty)
        let tabs = lookup("Tabs", in: main).submenu!
        tabs.delegate?.menuNeedsUpdate?(tabs)
        tabs.update()
        let tab = tabs.item(withTitle: "Browser")!
        precondition(tab.keyEquivalent == "2" && tab.keyEquivalentModifierMask == [.control])
        let tabKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control], timestamp: 0,
                                      windowNumber: firstWindow.windowNumber, context: nil, characters: "2",
                                      charactersIgnoringModifiers: "2", isARepeat: false, keyCode: 19)!
        precondition(main.performKeyEquivalent(with: tabKey))
        precondition(first.actions.last == "tab 1")

        secondWindow.makeKeyAndOrderFront(nil)
        secondWindow.makeKey()
        if useSuppliedFocus { fixture.suppliedKeyWindow = secondWindow }
        invoke(lookup("Close Pane", in: file))
        precondition(!second.closed && second.actions.last == "closeSelectedTab")
        let edit = lookup("Edit", in: main).submenu!
        let find = lookup("Find", in: edit).submenu!
        let findItem = lookup("Find…", in: find)
        invoke(findItem)
        precondition(second.actions.last == "closeSelectedTab")
        second.canFind = true
        invoke(findItem)
        precondition(second.actions.last == "find")

        let autoSave = lookup("Auto Save", in: file)
        invoke(autoSave)
        file.update()
        precondition(AppSettings.shared.isAutoSaveEnabled && autoSave.state == .on)
        let services = lookup("Services", in: main.items.first!.submenu!).submenu!
        precondition(app.servicesMenu === services)

        let finderPasteboard = NSPasteboard.withUniqueName()
        defer { finderPasteboard.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.path
        finderPasteboard.setPropertyList([folder], forType: NSPasteboard.PasteboardType("NSFilenamesPboardType"))
        var serviceError: NSString?
        delegate.openInQjiao(finderPasteboard, userData: nil, error: &serviceError)
        precondition(serviceError == nil && TerminalManager.receivedDirectories == [folder])

        QjiaoApplicationDelegate.openSettings()
        let settings = app.windows.first { $0.identifier?.rawValue == "settings" }!
        precondition(settings.frame.size == QjiaoWindowCoordinator.settingsSize && settings.isOpaque)
        settings.makeKey()
        if useSuppliedFocus { fixture.suppliedKeyWindow = settings }
        invoke(new)
        precondition(second.actions.last == "find")
        invoke(lookup("Close Pane", in: file))
        QjiaoApplicationDelegate.openSettings()
        precondition(app.windows.first { $0.identifier?.rawValue == "settings" } === settings)

        firstWindow.close()
        secondWindow.close()
        settings.close()
        precondition(first.closed && second.closed)
        precondition(!delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false))
        precondition(TerminalManager.managers.count == 3)
        TerminalManager.managers.last?.window?.close()
        app.delegate = nil
        print("PASS: native launch/restore, window chrome, focused menu routing, Ctrl-digit tabs, menu validation, Settings reuse and Dock reopen")
    }
}
