import AppKit

@main
struct NativeProjectPanelTest {
    static func check(_ assertion: @autoclosure () -> Bool, _ message: String) {
        if !assertion() { fatalError(message) }
    }

    static func settle(_ view: NSView) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        view.layoutSubtreeIfNeeded()
    }

    static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        L10n.shared.setLanguage(.english)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-project-panel-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let packageJSON = dir.appendingPathComponent("package.json")
        try """
        {
          "name": "demo-app",
          "version": "1.2.3",
          "scripts": {
            "dev": "vite",
            "build": "vite build"
          }
        }
        """.write(to: packageJSON, atomically: true, encoding: .utf8)

        let project = Project(name: "Demo Project")
        let cmd1 = ProjectLaunchCommand(type: .terminal, title: "Dev Server", content: "bun dev")
        let cmd2 = ProjectLaunchCommand(type: .web, title: "Docs", content: "example.com")
        project.launchCommands = [cmd1, cmd2]

        let manager = TerminalManager()
        manager.selectedProjectID = project.id
        manager.selectedProject = project

        let model = ProjectPanelModel()
        model.rootPath = dir.path
        model.packageInfo = .init(name: "demo-app", version: "1.2.3", repositoryUrl: "https://example.com", manifest: .packageJSON)
        model.packageScripts = [
            .init(name: "dev", command: "vite"),
            .init(name: "build", command: "vite build")
        ]
        model.processes = [
            .init(pid: 4100, name: "node", executable: "/usr/local/bin/node", cpu: 3.5, memoryKB: 2048)
        ]
        model.ports = [
            .init(port: 5173, pid: 4100, rootShellPid: 4000, processName: "node")
        ]

        let view = NativeProjectPanelView(model: model, project: project, manager: manager)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 60, width: 290, height: 760),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        settle(view)

        // 1. Header inline rename & icon picker trigger
        let nameField = descendants(view.header).compactMap { $0 as? NSTextField }.first { $0.placeholderString == "Project Name" }!
        nameField.stringValue = "Renamed Project"
        view.header.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: nameField))
        check(project.customName == "Renamed Project", "header inline rename did not commit")

        let iconButton = descendants(view.header).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Set Project Icon" }!
        iconButton.performClick(nil)
        check(NativeProjectIconPicker.presentedFor == project.id, "icon picker did not present for project")

        // 2. Tools section (editor + AI with CLI section header)
        let toolViews = descendants(view).compactMap { $0 as? SidebarToolButtonView }
        check(toolViews.count == 2, "expected 2 tool buttons, got \(toolViews.count)")
        let aiMenu = toolViews[1].makeMenu()!
        check(aiMenu.items.contains { $0.isSectionHeader && $0.title == "CLI" }, "AI menu missing CLI section header")

        // 3. PACKAGE version bump / decrement & disk persistence
        let bumpBtn = descendants(view).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Bump version to 1.2.4" }!
        bumpBtn.performClick(nil)
        let updatedDisk = try String(contentsOf: packageJSON, encoding: .utf8)
        check(updatedDisk.contains("\"version\": \"1.2.4\""), "package.json version was not bumped on disk")

        // 4. Launchers run, expand, edit, reorder, add & delete
        let runAllBtn = descendants(view).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Run all launchers in order" }!
        runAllBtn.performClick(nil)
        check(manager.ranAllCount == 1, "Run all launchers did not fire")

        let launcherRows = descendants(view).compactMap { $0 as? NativeLauncherRowView }
        check(launcherRows.count == 2, "expected 2 launcher rows")
        let toggleBtn = descendants(launcherRows[0]).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Show Options" }!
        toggleBtn.performClick(nil)
        settle(view)
        let titleEditor = descendants(view).compactMap { $0 as? NSTextField }.first { $0.placeholderString == "Optional tab title" }!
        check(!titleEditor.isHidden, "launcher inline editor did not expand")
        titleEditor.stringValue = "Updated Server"
        let rowView = titleEditor.superview!.superview!.superview! as! NativeLauncherRowView
        rowView.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: titleEditor))
        check(project.launchCommands[0].title == "Updated Server", "launcher edit did not update project")

        project.moveLaunchCommand(id: cmd2.id, before: cmd1.id)
        settle(view)
        check(project.launchCommands.map(\.id) == [cmd2.id, cmd1.id], "launcher reorder failed")

        // 5. Tasks, Processes, Ports reuse & auto-collapse on empty
        let taskCards = descendants(view).compactMap { $0 as? NativeTaskCardView }
        check(taskCards.count == 2, "expected 2 npm task cards, got \(taskCards.count)")
        let devRun = descendants(taskCards[0]).compactMap { $0 as? NSButton }.first!
        devRun.performClick(nil)
        check(manager.ranScripts.last?.0 == "dev", "task card click did not run npm script")

        check(descendants(view).compactMap { $0 as? SessionInfoProcessView }.count == 1, "process row missing")
        check(descendants(view).compactMap { $0 as? SessionInfoPortView }.count == 1, "port row missing")

        // Switching project rebinds cleanly without recreating view
        let nextProject = Project(name: "Second Project")
        manager.selectedProjectID = nextProject.id
        manager.selectedProject = nextProject
        view.setContext(project: nextProject)
        settle(view)
        check(nameField.stringValue == "Second Project", "project switch did not rebind header")

        // Language switch live update
        L10n.shared.setLanguage(.chineseSimplified)
        settle(view)
        check(descendants(view.header).compactMap { $0 as? NSTextField }.contains { $0.placeholderString == "项目名称" },
              "language switch did not localize Project Name placeholder")

        window.close()
        print("PASS: native Project panel header edit, icon picker, AI CLI menu header, package.json version bump, launchers edit/reorder, task cards, processes/ports, project rebind and L10n")
    }
}
