import AppKit

@MainActor
struct ProjectSidebarMenus {
    let manager: TerminalManager
    let groups: ProjectGroupStore
    weak var window: NSWindow?
    let openIconPicker: (Project, NSWindow) -> Void

    func project(_ project: Project, row: NativeProjectSidebarRow) -> NSMenu {
        let menu = makeMenu()
        add("Open in Finder", to: menu, symbol: "finder", enabled: project.selectedSession != nil) {
            guard let path = project.selectedSession?.currentDirectoryPath else { return }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        add("Open Config Folder", to: menu, symbol: "folder") {
            let path = ProjectConfigStore.projectDirectoryURL(for: project.id)
            do {
                try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
                NSWorkspace.shared.activateFileViewerSelecting([path])
            } catch { NSLog("qjiao: failed to open project configuration: %@", error.localizedDescription) }
        }
        menu.addItem(.separator())
        let id = project.id
        add("Rename…", to: menu) { [weak row] in Task { @MainActor [weak row] in row?.beginEdit(projectID: id, description: false) } }
        add("Edit Description…", to: menu) { [weak row] in Task { @MainActor [weak row] in row?.beginEdit(projectID: id, description: true) } }
        add("Change Icon…", to: menu) {
            Task { @MainActor in if let window { openIconPicker(project, window) } }
        }
        add("Use Automatic Title", to: menu, checked: project.useAutoTitle) { project.useAutoTitle.toggle() }
        menu.addItem(.separator())

        let meta = LocalAIProjectMetaTaskStore.shared
        let icon = LocalAIIconTaskStore.shared
        if meta.isRunning(id) {
            add("Cancel AI Name & Desc & Icon", to: menu, symbol: "xmark.circle") { meta.cancel(id) }
        } else {
            add("AI Name & Desc & Icon", to: menu, symbol: "wand.and.stars", enabled: LocalAI.isEnabled && !icon.isRunning(id)) {
                meta.start(for: project)
            }
        }
        if icon.isRunning(id) {
            add("Cancel AI Select Icon", to: menu, symbol: "xmark.circle") { icon.cancel(id) }
        } else {
            add("AI Select Icon", to: menu, symbol: "sparkles", enabled: LocalAI.isEnabled && !meta.isRunning(id)) {
                icon.start(for: project)
            }
        }
        menu.addItem(.separator())
        lazySubmenu("Theme", in: menu) { submenu in
            let reset = add("Follow Global Settings", to: submenu, checked: project.theme.followsGlobal) { project.theme = .global }
            reset.image = ThemePreviewImageRenderer.image(for: [Theme.globalDefinition(dark: false), Theme.globalDefinition(dark: true)])
            submenu.addItem(.separator())
            for dark in [false, true] { themeSide(project, dark: dark, in: submenu) }
        }
        menu.addItem(.separator())
        let groupMenu = makeMenu("Move to Group")
        for group in groups.userGroups {
            groupMenu.addItem(NativeMenuAction.item(title: group.displayName,
                                                     checked: (project.groupID ?? ProjectGroup.personalID) == group.id && !project.isArchived) {
                manager.assign(project, toGroupID: group.id)
            })
        }
        if (project.groupID ?? ProjectGroup.personalID) != ProjectGroup.personalID {
            groupMenu.addItem(.separator())
            add("Ungroup", to: groupMenu, symbol: "minus.circle") { manager.ungroupProject(project) }
        }
        submenu(groupMenu, in: menu)
        if project.isArchived {
            add("Unarchive Project", to: menu, symbol: "tray.and.arrow.up") { manager.unarchiveProject(project) }
        } else {
            add("Archive Project", to: menu, symbol: "archivebox") { manager.archiveProject(project) }
        }
        menu.addItem(.separator())
        add("Close Project", to: menu) { close(project) }
        add("Delete Project", to: menu, symbol: "trash") {
            if NSEvent.modifierFlags.contains(.command) { manager.deleteProject(project) }
            else {
                confirm("Delete Project?", description: "This will remove the project from the list and delete its local configurations and notes.",
                        action: "Delete Project") { manager.deleteProject(project) }
            }
        }
        return menu
    }

    private func themeSide(_ project: Project, dark: Bool, in menu: NSMenu) {
        let selected = dark ? project.theme.dark : project.theme.light
        let fallback = Theme.globalDefinition(dark: dark)
        let current = Theme.definition(named: selected ?? "") ?? fallback
        let item = lazySubmenu(dark ? "Dark colors" : "Light colors", in: menu) { colors in
            let reset = add("Follow Global Settings", to: colors, checked: selected == nil) {
                project.theme = dark ? project.theme.withDark(nil) : project.theme.withLight(nil)
            }
            reset.image = ThemePreviewImageRenderer.image(for: [fallback])
            colors.addItem(.separator())
            @MainActor func addThemes(_ names: [String], to submenu: NSMenu) {
                for name in names {
                    let item = NativeMenuAction.item(title: name, checked: selected == name) {
                        project.theme = dark ? project.theme.withDark(name) : project.theme.withLight(name)
                    }
                    item.image = ThemePreviewImageRenderer.image(for: [Theme.definition(named: name) ?? fallback])
                    submenu.addItem(item)
                }
            }
            let custom = ThemeMenuCatalog.custom(dark: dark)
            if !custom.isEmpty { lazySubmenu("Custom Themes", in: colors) { addThemes(custom, to: $0) } }
            addThemes(ThemeMenuCatalog.primary(dark: dark), to: colors)
            lazySubmenu("Cool", in: colors) { addThemes(ThemeMenuCatalog.cool(dark: dark), to: $0) }
            lazySubmenu("Warm", in: colors) { addThemes(ThemeMenuCatalog.warm(dark: dark), to: $0) }
            colors.addItem(.separator())
            lazySubmenu(dark ? "All Dark Themes" : "All Light Themes", in: colors) {
                addThemes(ThemeMenuCatalog.allIncludingCustom(dark: dark), to: $0)
            }
        }
        item.image = ThemePreviewImageRenderer.image(for: [current])
    }

    func close(_ project: Project) {
        if NSEvent.modifierFlags.contains(.command) || project.tabs.isEmpty { manager.closeProject(project) }
        else {
            confirm("Close Project?", description: "This will close all tabs and terminal sessions in this project.",
                    action: "Close Project") { manager.closeProject(project) }
        }
    }

    func group(_ group: ProjectGroup) -> NSMenu {
        let menu = makeMenu()
        if group.isRenamable { add("Rename Group", to: menu) { renameGroup(group) } }
        if group.isDeletable {
            add("Delete Group", to: menu, symbol: "trash") {
                confirm("Delete Group?", description: "Projects in this group will move to Current.", action: "Delete Group") {
                    manager.deleteProjectGroup(id: group.id)
                }
            }
        }
        if group.isRenamable || group.isDeletable { menu.addItem(.separator()) }
        add("New Group", to: menu) { renameGroup(groups.addGroup()) }
        return menu
    }

    func renameGroup(_ group: ProjectGroup) {
        guard group.isRenamable else { return }
        Task { @MainActor in
            let alert = NSAlert()
            alert.messageText = L10n.t("Rename Group")
            let field = NSTextField(string: group.displayName)
            field.frame = NSRect(x: 0, y: 0, width: 250, height: 22)
            field.setAccessibilityLabel(L10n.t("Rename Group"))
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: L10n.t("OK"))
            alert.addButton(withTitle: L10n.t("Cancel"))
            present(alert) { groups.renameGroup(id: group.id, to: field.stringValue) }
        }
    }

    func appearance() -> NSMenu {
        let menu = makeMenu()
        let settings = AppSettings.shared
        for theme in AppTheme.allCases {
            menu.addItem(NativeMenuAction.item(title: theme.title, checked: theme == settings.theme) { settings.theme = theme })
        }
        menu.addItem(.separator())
        add("Appearance Settings", to: menu, QjiaoApplicationDelegate.openSettings)
        return menu
    }

    func more() -> NSMenu {
        let menu = makeMenu()
        add("Open Folder…", to: menu, symbol: "folder") { manager.promptOpenProjectFolder() }
        menu.addItem(.separator())
        add("AI Organize All", to: menu, symbol: "wand.and.stars", enabled: LocalAI.isEnabled) {
            for project in manager.activeProjects { LocalAIProjectMetaTaskStore.shared.start(for: project) }
        }
        menu.addItem(.separator())
        add("Archive All", to: menu, symbol: "archivebox") { manager.archiveAllProjects() }
        add("Clean Empty Projects", to: menu, symbol: "trash") { cleanEmptyProjects() }
        return menu
    }

    func showError(_ title: String, message: String, onClose: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = L10n.t(title)
        alert.informativeText = message
        alert.addButton(withTitle: L10n.t("OK"))
        present(alert, onConfirm: onClose)
    }

    private func cleanEmptyProjects() {
        let projects = manager.projects.filter {
            $0.sessions.isEmpty && ($0.customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        guard !projects.isEmpty else {
            showError("No Empty Projects Found", message: L10n.t("There are no projects without terminals and without custom names.")) {}
            return
        }
        let alert = NSAlert()
        alert.messageText = L10n.t("Clean Empty Projects?")
        alert.informativeText = L10n.format("Found %lld projects matching cleanup conditions, clean up?", Int64(projects.count))
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.t("Clean Up"))
        alert.addButton(withTitle: L10n.t("Cancel"))
        present(alert) {
            let removable = projects.filter { project in
                manager.projects.contains(where: { $0 === project }) && project.sessions.isEmpty &&
                    (project.customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
            for project in removable { manager.deleteProject(project) }
            showError("Cleanup Complete", message: L10n.format("Cleaned up %lld projects.", Int64(removable.count))) {}
        }
    }

    private func confirm(_ title: String, description: String, action: String, run: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = L10n.t(title)
        alert.informativeText = L10n.t(description)
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.t(action))
        alert.addButton(withTitle: L10n.t("Cancel"))
        present(alert, onConfirm: run)
    }

    private func present(_ alert: NSAlert, onConfirm: @escaping () -> Void) {
        if let window, window.attachedSheet == nil {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn { onConfirm() }
            }
        } else if alert.runModal() == .alertFirstButtonReturn { onConfirm() }
    }

    private func makeMenu(_ title: String = "") -> NSMenu {
        let menu = NSMenu(title: L10n.t(title))
        menu.autoenablesItems = false
        return menu
    }

    @discardableResult
    private func add(_ key: String, to menu: NSMenu, symbol: String? = nil, enabled: Bool = true,
                     checked: Bool = false, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = NativeMenuAction.item(title: L10n.t(key), checked: checked, action: action)
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        item.isEnabled = enabled
        menu.addItem(item)
        return item
    }

    @discardableResult
    private func submenu(_ child: NSMenu, in parent: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: child.title, action: nil, keyEquivalent: "")
        item.submenu = child
        parent.addItem(item)
        return item
    }

    @discardableResult
    private func lazySubmenu(_ title: String, in parent: NSMenu, build: @escaping (NSMenu) -> Void) -> NSMenuItem {
        let child = makeMenu(title)
        let placeholder = NSMenuItem()
        placeholder.isEnabled = false
        child.addItem(placeholder)
        let item = submenu(child, in: parent)
        let loader = SidebarMenuLoader(build: build)
        child.delegate = loader
        item.representedObject = loader
        return item
    }
}

private final class SidebarMenuLoader: NSObject, NSMenuDelegate {
    private var build: ((NSMenu) -> Void)?
    init(build: @escaping (NSMenu) -> Void) { self.build = build }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let fill = build else { return }
        build = nil
        menu.removeAllItems()
        fill(menu)
    }
}
